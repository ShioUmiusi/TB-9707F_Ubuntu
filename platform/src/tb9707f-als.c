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
 *   - manual override: a brightness change we did not write becomes a gain
 *     anchor, gain = chosen / curve(lux), clamped 0.4..4.0, persisted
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

#define LUX_TAU_S 0.5    /* seconds: also hides the sensor's discrete lux steps */
#define DEADBAND 0.02     /* ignore sub-2% light changes (sensor noise) */
#define HOLD_BAND 0.10    /* release the hold after a 10% light change */
#define RISE_COUNTS 30
#define FALL_COUNTS 14
#define GAIN_MIN 0.4
#define GAIN_MAX 4.0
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
	double gain;
	bool hold;
	double hold_lux;
	double raw_lux;
	double smooth_lux;
	double last_lux;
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

static int counts_for(double lux, const struct als *a, double gain)
{
	double c = pct_for_lux(lux, a) / 100.0 * (double)a->max * gain;
	if (c < 0)
		return 0;
	if (c > a->max)
		return a->max;
	return (int)(c + 0.5);
}

/* --- gain -------------------------------------------------------------- */

static double load_gain(void)
{
	FILE *f = fopen(GAIN_FILE, "r");
	double g = 1.0;
	if (f) {
		if (fscanf(f, "%lf", &g) != 1)
			g = 1.0;
		fclose(f);
	}
	if (g < GAIN_MIN)
		g = GAIN_MIN;
	if (g > GAIN_MAX)
		g = GAIN_MAX;
	return g;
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
/* 0 lux is a real reading (deep shadow); only a failed read is -1 */
	if (lux < 0)
		return;
	if (a->last_lux > 0 && fabs(lux - a->last_lux) / a->last_lux < DEADBAND)
		return;
	a->last_lux = lux;
	a->raw_lux = lux;
}

static void update_target(struct als *a)
{
	double t = now_s(), dt = t - a->last_tick, alpha;

	a->last_tick = t;
	if (a->raw_lux < 0)
		return;
	dt = dt <= 0 ? TICK_US / 1e6 : dt;
	alpha = 1.0 - exp(-dt / LUX_TAU_S);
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
	a->target = counts_for(a->smooth_lux < MIN_LUX ? MIN_LUX : a->smooth_lux, a, a->gain);
}

static void tick(struct als *a)
{
	int delta;

	update_target(a);
	delta = a->target - a->value;
	if (delta) {
		/* Proportional approach: large errors still move at the capped
		 * rate, small ones creep a few counts per tick, so the eye sees a
		 * continuous change instead of a few visible levels. */
		int cap = delta > 0 ? RISE_COUNTS : FALL_COUNTS;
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
	double base;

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
	base = counts_for(a->smooth_lux, a, 1.0);
	if (base <= 0)
		return;
	a->gain = now / base;
	if (a->gain < GAIN_MIN)
		a->gain = GAIN_MIN;
	if (a->gain > GAIN_MAX)
		a->gain = GAIN_MAX;
	save_gain(a->gain);
	a->value = now;
	a->target = now;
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

static int on_poll(sd_event_source *s, uint64_t usec, void *userdata)
{
	struct als *a = userdata;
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
	usec += POLL_US;
	sd_event_source_set_time(s, usec);
	sd_event_source_set_enabled(s, SD_EVENT_ONESHOT);
	return 0;
}

static int on_tick(sd_event_source *s, uint64_t usec, void *userdata)
{
	struct als *a = userdata;
	tick(a);
	usec += TICK_US;
	sd_event_source_set_time(s, usec);
	sd_event_source_set_enabled(s, SD_EVENT_ONESHOT);
	return 0;
}

static int on_watch(sd_event_source *s, uint64_t usec, void *userdata)
{
	struct als *a = userdata;
	watch_manual(a);
	usec += WATCH_US;
	sd_event_source_set_time(s, usec);
	sd_event_source_set_enabled(s, SD_EVENT_ONESHOT);
	return 0;
}

static int on_signal(sd_event_source *s, const struct signalfd_siginfo *si, void *userdata)
{
	struct als *a = userdata;
	(void)s;
	(void)si;
	if (a->claimed) {
		sd_bus_call_method(a->bus, DEST, PATH, IFACE, "ReleaseLight", NULL, NULL, NULL);
		a->claimed = false;
	}
	return 0;
}

/* --- self test --------------------------------------------------------- */

static int self_test(void)
{
	struct als a;
	int prev = -1, i;
	double base;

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
	base = counts_for(100, &a, 1.0);
	if (abs(counts_for(100, &a, 2.0) - (int)(2 * base + 0.5)) > 1)
		return 6;
	if (abs(counts_for(100, &a, 0.5) - (int)(base / 2 + 0.5)) > 1)
		return 7;
	if (counts_for(1e9, &a, GAIN_MAX) != a.max)
		return 8;

	puts("ok: monotone, log-linear inside every knot interval, gain scales the curve");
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
	sd_event *event = NULL;
	sd_event_source *src = NULL;
	uint64_t usec;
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
	a.gain = load_gain();
	a.last_tick = now_s();

	r = sd_bus_default_system(&a.bus);
	if (r < 0) {
		logmsg("no system bus: %s", strerror(-r));
		return 1;
	}
	/* the light sensor reads 0.0 until a client claims it */
	for (int i = 0; i < 20 && claim(&a) < 0; i++)
		sleep(1);

	r = sd_event_default(&event);
	if (r < 0) {
		logmsg("no event loop: %s", strerror(-r));
		return 1;
	}
	sd_event_add_signal(event, NULL, SIGTERM | SIGINT, on_signal, &a);
	sd_event_now(event, CLOCK_MONOTONIC, &usec);
	sd_event_add_time(event, &src, CLOCK_MONOTONIC, usec + POLL_US, 0, on_poll, &a);
	sd_event_add_time(event, &src, CLOCK_MONOTONIC, usec + TICK_US, 0, on_tick, &a);
	sd_event_add_time(event, &src, CLOCK_MONOTONIC, usec + WATCH_US, 0, on_watch, &a);

	logmsg("started: max=%d value=%d gain=%.3f knots=%d claimed=%d",
	       a.max, a.value, a.gain, a.nknots, a.claimed);
	return sd_event_loop(event) < 0 ? 1 : 0;
}
