/*
 * tb9707f-als -- ambient light to backlight, perceptual curve.
 *
 * Reads the ambient light level from iio-sensor-proxy over the system bus,
 * maps it through a log-interpolated calibration curve, and writes the
 * backlight in small register steps.
 *
 * Why C and libsystemd and nothing else: the interpreter must not be part of
 * the platform.  Python's version changes with every distro release and takes
 * the daemon with it; libsystemd is part of the init system, already present
 * on every image we ship, and its ABI has not moved in a decade.  No glib, no
 * GObject introspection, no third-party libraries.
 *
 * Semantics (unchanged from the Python prototype):
 *   - curve knots:  /etc/tb9707f/als.conf, "lux percent" per line, ascending
 *   - interpolation: linear in log(lux), so equal light ratios move the same
 *     number of percent
 *   - motion: EWMA on lux (tau 0.15 s), then approach the target in register
 *     counts, +30 / -14 per 16 ms tick
 *   - manual override: a brightness change we did not write becomes an
 *     additive offset in percent, offset = chosen% - curve%(lux), -100..100,
 *     persisted in /var/lib/tb9707f/als-gain
 *   - hold: the user's value wins until lux moves more than 10 %
 *   - claim: the light sensor must be claimed or LightLevel reads 0.0
 *
 * Build:  cc -O2 -Wall -Wextra -o tb9707f-als tb9707f-als.c $(pkg-config --cflags --libs libsystemd) -lm
 * Test:   ./tb9707f-als --self-test
 */

#define _GNU_SOURCE
#include <errno.h>
#include <math.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <systemd/sd-event.h>
#include <time.h>
#include <sys/stat.h>
#include <unistd.h>

#define BACKLIGHT_DIR "/sys/class/backlight/ktz8866-backlight"
#define KNOTS_FILE "/etc/tb9707f/als.conf"
#define GAIN_FILE "/var/lib/tb9707f/als-gain"

#define DEST "net.hadess.SensorProxy"
#define PATH "/net/hadess/SensorProxy"
#define IFACE "net.hadess.SensorProxy"

#define POLL_US (200 * 1000)   /* light level sampling */
#define TICK_US (16 * 1000)    /* control loop */
#define WATCH_US (1000 * 1000) /* manual-brightness watch */

#define LUX_TAU_UP_S 0.10   /* brightening: follow at once */
#define LUX_TAU_DOWN_S 0.80 /* darkening: creep down, like Android */
#define DEBOUNCE_UP_S 0.0   /* accept a brighter reading immediately */
#define DEBOUNCE_DOWN_S 0.50 /* a darker reading must persist before it dims */
#define DEADBAND 0.02     /* ignore sub-2% light changes (sensor noise) */
#define HOLD_BAND 0.10    /* release the hold after a 10% light change */
#define MAX_STEP 6        /* counts per 16 ms tick = 0.29% of the range; three
                          * ticks (50 ms) stay under the ~1% visibility threshold */
#define MANUAL_EPS 8      /* counts: below this a change is not the user */

#define MAX_KNOTS 32
#define MIN_LUX 0.5       /* curve floor: sensor 0 lux = very dark, not "no data" */

struct knot {
	double lux;
	double pct;
};

struct als {
	struct knot knots[MAX_KNOTS];
	int nknots;
	int max;          /* max_brightness */
	int value;        /* current register value */
	int target;
	int last_written;  /* what we last put in sysfs: distinguishes our writes from the user's */
	double offset;   /* percentage points added to the curve, -100..100 */
	bool hold;
	double hold_lux;
	double raw_lux;
	double smooth_lux;
	double last_lux;
	double hist[3];   /* last three samples: median kills single-sample spikes */
	int hist_n;
	double cand_lux;  /* debounce candidate */
	double cand_since;
	bool have_cand;
	bool have_smooth;
	double last_tick; /* monotonic seconds */
	sd_bus *bus;
	bool claimed;
};

static int logmsg(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
	return 0;
}

static double now_s(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static int read_int_file(const char *path, int dflt)
{
	FILE *f = fopen(path, "r");
	int v;
	if (!f)
		return dflt;
	if (fscanf(f, "%d", &v) != 1)
		v = dflt;
	fclose(f);
	return v;
}

static void write_brightness(int v)
{
	char p[256];
	FILE *f;
	snprintf(p, sizeof p, "%s/brightness", BACKLIGHT_DIR);
	f = fopen(p, "w");
	if (!f) {
		static int once;
		if (!once++) logmsg("write_brightness %s: %s", p, strerror(errno));
		return;
	}
	fprintf(f, "%d\n", v);
	fclose(f);
	if (getenv("ALS_DEBUG"))
		logmsg("w %d", v);
}

/* --- curve ------------------------------------------------------------- */

static void load_knots(struct als *a)
{
	static const struct knot def[] = {
		{3, 3}, {10, 6}, {50, 12}, {100, 18}, {300, 32},
		{1000, 55}, {3000, 80}, {10000, 100},
	};
	FILE *f = fopen(KNOTS_FILE, "r");
	int n = 0;

	if (f) {
		double l, p;
		while (n < MAX_KNOTS && fscanf(f, "%lf %lf", &l, &p) == 2)
			if (l > 0 && p >= 0) {
				a->knots[n].lux = l;
				a->knots[n].pct = p;
				n++;
			}
		fclose(f);
	}
	if (n < 2) {
		memcpy(a->knots, def, sizeof def);
		n = (int)(sizeof def / sizeof def[0]);
	}
	a->nknots = n;
}

static double pct_for_lux(double lux, const struct als *a)
{
	int i;

	if (lux <= a->knots[0].lux)
		return a->knots[0].pct;
	for (i = 1; i < a->nknots; i++) {
		const struct knot *l0 = &a->knots[i - 1], *l1 = &a->knots[i];
		if (lux <= l1->lux) {
			double t = (log(lux) - log(l0->lux)) / (log(l1->lux) - log(l0->lux));
			return l0->pct + t * (l1->pct - l0->pct);
		}
	}
	return a->knots[a->nknots - 1].pct;
}

static int counts_for(double lux, const struct als *a, double offset_pct)
{
	double p = pct_for_lux(lux, a) + offset_pct;
	double c;

	/* additive, so any slider position is reachable: a multiplicative gain
	 * clamped to 0.4..4.0 could not follow a drag above curve*4 and the
	 * daemon pulled the value back (measured: wrote 1000, fell to 946). */
	if (p < 0)
		p = 0;
	if (p > 100)
		p = 100;
	c = p / 100.0 * (double)a->max;
	return (int)(c + 0.5);
}

/* --- user offset ------------------------------------------------------- */

static double load_offset(void)
{
	FILE *f = fopen(GAIN_FILE, "r");
	double o = 0.0;

	if (f) {
		if (fscanf(f, "%lf", &o) != 1)
			o = 0.0;
		fclose(f);
	}
	/* older files held a gain (0.4..4.0); anything in that range but not 1.0
	 * is really a stale gain -- treat as no offset rather than a huge shift */
	if (o > -1.0 && o < 1.0)
		o = 0.0;
	if (o < -100.0)
		o = -100.0;
	if (o > 100.0)
		o = 100.0;
	return o;
}

static void save_gain(double g)
{
	FILE *f;
	mkdir("/var/lib/tb9707f", 0755);
	f = fopen(GAIN_FILE, "w");
	if (!f)
		return;
	fprintf(f, "%.4f\n", g);
	fclose(f);
}

/* --- control ----------------------------------------------------------- */

static void feed_lux(struct als *a, double lux)
{
	double x, y, z, t, m, ref, now;

	/* 0 lux is a real reading (deep shadow); only a failed read is -1 */
	if (lux < 0)
		return;
	a->hist[0] = a->hist[1];
	a->hist[1] = a->hist[2];
	a->hist[2] = lux;
	if (a->hist_n < 3) {
		a->hist_n++;
		if (a->raw_lux < 0) {          /* first sample: adopt it */
			a->raw_lux = lux;
			a->last_lux = lux;
		}
		return;
	}
	/* median of the last three: one stray reading (a hand crossing, a
	 * specular highlight) cannot move the target at all */
	x = a->hist[0]; y = a->hist[1]; z = a->hist[2];
	if (x > y) { t = x; x = y; y = t; }
	if (y > z) { t = y; y = z; z = t; }
	if (x > y) { t = x; x = y; y = t; }
	m = y;
	ref = a->raw_lux > 1.0 ? a->raw_lux : 1.0;
	if (fabs(m - a->raw_lux) / ref < DEADBAND)
		return;
	now = now_s();
	if (!a->have_cand || fabs(m - a->cand_lux) / (a->cand_lux > 1 ? a->cand_lux : 1) > DEADBAND) {
		a->cand_lux = m;
		a->cand_since = now;
		a->have_cand = true;
		if (m > a->raw_lux && DEBOUNCE_UP_S > 0)
			return;
		if (m <= a->raw_lux && DEBOUNCE_DOWN_S > 0)
			return;
	} else if (now - a->cand_since < (m > a->raw_lux ? DEBOUNCE_UP_S : DEBOUNCE_DOWN_S)) {
		return;
	}
	a->raw_lux = m;
	a->last_lux = m;
	a->have_cand = false;
}

static void update_target(struct als *a)
{
	double t = now_s(), dt = t - a->last_tick, alpha;

	a->last_tick = t;
	if (a->raw_lux < 0)
		return;
	dt = dt <= 0 ? TICK_US / 1e6 : dt;
	/* asymmetric: brightening follows at once, darkening creeps in */
	alpha = 1.0 - exp(-dt / (a->raw_lux > a->smooth_lux ? LUX_TAU_UP_S : LUX_TAU_DOWN_S));
	if (!a->have_smooth) {
		a->smooth_lux = a->raw_lux;
		a->have_smooth = true;
	} else {
		a->smooth_lux += alpha * (a->raw_lux - a->smooth_lux);
	}
	if (a->hold) {
		if (a->hold_lux > 0 &&
		    fabs(a->raw_lux - a->hold_lux) / a->hold_lux < HOLD_BAND) {
			a->target = a->value;
			return;
		}
		a->hold = false;
	}
	a->target = counts_for(a->smooth_lux < MIN_LUX ? MIN_LUX : a->smooth_lux, a, a->offset);
}

static void tick(struct als *a)
{
	int delta;

	update_target(a);
	delta = a->target - a->value;
	if (delta) {
		/* Fixed ceiling, proportional inside it: 116 counts of input step become
		 * ~20 ticks of 6 (0.33 s), never a jump the eye can resolve. */
		int cap = MAX_STEP;
		int step = abs(delta) / 8 + 1;
		if (step > cap)
			step = cap;
		if (delta > 0)
			delta = step;
		else
			delta = -step;
		a->value += delta;
		if (a->value < 0)
			a->value = 0;
		if (a->value > a->max)
			a->value = a->max;
		write_brightness(a->value);
		a->last_written = a->value;
	}
}

static void watch_manual(struct als *a)
{
	int now = read_int_file(BACKLIGHT_DIR "/brightness", a->value);
	
	/* zero is idle-dim or screen-off, not the user */
	if (now <= 0 || now == a->value)
		return;
	/* Our own writes must not look like a user change. Compare against the
	 * last value *we* wrote, not against target: during a ramp those two
	 * differ by more than MANUAL_EPS and the anchor would fire mid-ramp. */
	if (abs(now - a->last_written) <= 1)
		return;
	if (!a->have_smooth || a->smooth_lux <= 0)
		return;
	a->offset = (double)now * 100.0 / (double)a->max - pct_for_lux(a->smooth_lux, a);
	if (a->offset < -100.0)
		a->offset = -100.0;
	if (a->offset > 100.0)
		a->offset = 100.0;
	save_gain(a->offset);
	a->value = now;
	a->target = now;
	a->last_written = now;   /* so the next tick reads it as ours */
	a->hold = true;
	a->hold_lux = a->raw_lux;
}

/* --- bus --------------------------------------------------------------- */

static int claim(struct als *a)
{
	sd_bus_error err = SD_BUS_ERROR_NULL;
	int r;

	r = sd_bus_call_method(a->bus, DEST, PATH, IFACE, "ClaimLight", &err, NULL, NULL);
	if (r < 0) {
		logmsg("claim failed: %s", err.message ? err.message : strerror(-r));
		sd_bus_error_free(&err);
		return r;
	}
	a->claimed = true;
	return 0;
}

static int read_lux(struct als *a, double *lux)
{
	sd_bus_error err = SD_BUS_ERROR_NULL;
	int r;

	r = sd_bus_get_property_trivial(a->bus, DEST, PATH, IFACE, "LightLevel", &err, 'd', lux);
	if (r < 0) {
		sd_bus_error_free(&err);
		return r;
	}
	return 0;
}

static void do_poll(struct als *a)
{
	double lux = 0;

	if (!a->claimed)
		claim(a);
	{
		static int errs;
		int r = read_lux(a, &lux);
		if (r == 0)
			feed_lux(a, lux);
		else if (errs++ < 5)
			logmsg("read_lux failed: %s", strerror(-r));
	}
}



static volatile sig_atomic_t stop;

static void on_signal(int sig)
{
	(void)sig;
	stop = 1;
}

/* --- self test --------------------------------------------------------- */

static int self_test(void)
{
	struct als a;
	int prev = -1, i;
	
	memset(&a, 0, sizeof a);
	a.max = 2047;
	load_knots(&a);
	if (a.nknots < 2)
		return 1;

	if (fabs(pct_for_lux(0.1, &a) - a.knots[0].pct) > 1e-9)
		return 2;
	if (fabs(pct_for_lux(1e9, &a) - a.knots[a.nknots - 1].pct) > 1e-9)
		return 3;
	for (i = 0; i < a.nknots; i++) {
		int v = (int)(pct_for_lux(a.knots[i].lux, &a) + 0.5);
		if (v < prev)
			return 4;
		prev = v;
	}
	/* geometric mean of two knots must land on the midpoint percentage */
	for (i = 1; i < a.nknots; i++) {
		double mid = sqrt(a.knots[i - 1].lux * a.knots[i].lux);
		double want = (a.knots[i - 1].pct + a.knots[i].pct) / 2.0;
		if (fabs(pct_for_lux(mid, &a) - want) > 1e-6)
			return 5;
	}
	/* additive offset: +10 points must add 10% of the range */
	{
		int a100 = counts_for(100, &a, 0.0), b100 = counts_for(100, &a, 10.0);
		int want = a100 + (int)(0.10 * a.max + 0.5);
		if (want > a.max)
			want = a.max;
		if (abs(b100 - want) > 1)
			return 6;
		if (counts_for(100, &a, -100.0) != 0)
			return 7;
	}
	if (counts_for(1e9, &a, 50.0) != a.max)
		return 8;

	puts("ok: monotone, log-linear inside every knot interval, offset adds percent points");
	{
		double luxes[] = {1, 10, 100, 300, 1000, 10000};
		for (i = 0; i < 6; i++)
			printf("  %6g lux -> %5.1f %%  (%4d counts)\n", luxes[i],
			       pct_for_lux(luxes[i], &a),
			       (int)(pct_for_lux(luxes[i], &a) / 100 * 2047 + 0.5));
	}
	return 0;
}

int main(int argc, char **argv)
{
	struct als a;
	int r;

	if (argc > 1 && strcmp(argv[1], "--self-test") == 0)
		return self_test();

	memset(&a, 0, sizeof a);
	a.raw_lux = -1;   /* unknown until the first successful read */
	load_knots(&a);
	a.max = read_int_file(BACKLIGHT_DIR "/max_brightness", 2047);
	a.value = read_int_file(BACKLIGHT_DIR "/brightness", 0);
	a.target = a.value;
	a.last_written = a.value;
	a.offset = load_offset();
	a.last_tick = now_s();

	r = sd_bus_default_system(&a.bus);
	if (r < 0) {
		logmsg("no system bus: %s", strerror(-r));
		return 1;
	}
	/* the light sensor reads 0.0 until a client claims it */
	for (int i = 0; i < 20 && claim(&a) < 0; i++)
		sleep(1);

	if (signal(SIGTERM, on_signal) == SIG_ERR || signal(SIGINT, on_signal) == SIG_ERR) {
		logmsg("cannot install signal handlers");
		return 1;
	}

	logmsg("started: max=%d value=%d offset=%.2f knots=%d claimed=%d",
	       a.max, a.value, a.offset, a.nknots, a.claimed);

	/* Plain paced loop, one clock_nanosleep per tick, target always recomputed
	 * from the real clock. No event-loop timer: sd-event multiplexes every timer
	 * onto one timerfd and we measured the ramp running at the bus cadence
	 * (250 ms) instead of 16 ms, plus catch-up bursts after a blocking call. */
	{
		struct timespec next;
		unsigned long n = 0;

		while (!stop) {
			clock_gettime(CLOCK_MONOTONIC, &next);
			next.tv_nsec += (long)TICK_US * 1000;
			while (next.tv_nsec >= 1000000000L) {
				next.tv_sec++;
				next.tv_nsec -= 1000000000L;
			}
			clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
			if (stop)
				break;
			n++;
			/* check the user *before* writing: our own write lands within
			 * 17 ms and would erase the user's value before we ever saw it
			 * (measured: echo 700 -> read back 1537). */
			watch_manual(&a);
			tick(&a);
			if (n % (POLL_US / TICK_US) == 0)
				do_poll(&a);
		}
	}
	sd_bus_call_method(a.bus, DEST, PATH, IFACE, "ReleaseLight", NULL, NULL, NULL);
	return 0;
}
