#include <linux/uinput.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <string.h>
#include <signal.h>

int main(void) {
    char id[64] = {0};
    int dt = open("/proc/device-tree/compatible", O_RDONLY);
    if (dt < 0 || read(dt,id,sizeof(id)-1) < 1 || strcmp(id,"lenovo,tb9707f"))
        return 2;
    close(dt);
    int fd = open("/dev/uinput", O_WRONLY | O_CLOEXEC);
    struct uinput_setup board = {
        .id.bustype = BUS_VIRTUAL,
        .name = "TB-9707F Tablet Mode"
    };
    struct input_event state[] = {
        { .type=EV_SW, .code=SW_TABLET_MODE, .value=1 },
        { .type=EV_SYN, .code=SYN_REPORT }
    };
    if (fd < 0 || ioctl(fd, UI_SET_EVBIT, EV_SW) ||
        ioctl(fd, UI_SET_SWBIT, SW_TABLET_MODE) ||
        ioctl(fd, UI_DEV_SETUP, &board) || ioctl(fd, UI_DEV_CREATE) ||
        write(fd,state,sizeof(state)) != sizeof(state)) {
        perror("TB-9707F tablet mode");
        return 1;
    }
    for (;;) pause();
}
