/*
 * Press-and-hold buttons for the installer initramfs (touchscreen + tty0).
 *
 *   glu-touch ACTION EXIT SELECTED MODE [TEXT_LINE...] -- [DISK_NAME...]
 *
 * Exit status: 0 action, 10 exit, 20+disk index, 2 keyboard, 3 no touchscreen, 4 error.
 *
 * The WR6 kernel is 32-bit and no 32-bit libc is assumed on the build host, so
 * this uses raw system calls only. Build with touch/build.sh.
 */
#include <linux/input-event-codes.h>
#include <linux/ioctl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <linux/vt.h>

/* linux/input.h needs libc headers, so declare the 32-bit ABI used here. */
struct input_event { long sec, usec; unsigned short type, code; int value; };
struct input_absinfo { int value, minimum, maximum, fuzz, flat, resolution; };
#define EVIOCGBIT(ev, len) _IOC(_IOC_READ, 'E', 0x20 + (ev), len)
#define EVIOCGABS(abs) _IOR('E', 0x40 + (abs), struct input_absinfo)
#define EVIOCGPROP(len) _IOC(_IOC_READ, 'E', 0x09, len)

#define HOLD_ACTION_MS 3000
#define HOLD_EXIT_MS 1000
#define MAX_DEVICES 32
#define MAX_DISKS 128
#define DISK_BUTTON_ROWS 2
#define DISK_SLOTS 3
#define CORNER_RADIUS 5

#define SYS_exit 1
#define SYS_read 3
#define SYS_write 4
#define SYS_open 5
#define SYS_close 6
#define SYS_lseek 19
#define SYS_ioctl 54
#define SYS_nanosleep 162
#define SYS_poll 168
#define SYS_clock_gettime 265

static long sys3(long n, long a, long b, long c)
{
    long r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b), "d"(c) : "memory");
    return r;
}

/* The compiler may emit calls to these even with -ffreestanding. */
void *memset(void *d, int c, unsigned n)
{
    volatile char *p = d;
    while (n--)
        *p++ = c;
    return d;
}

void *memcpy(void *d, const void *s, unsigned n)
{
    volatile char *p = d;
    const char *q = s;
    while (n--)
        *p++ = *q++;
    return d;
}

struct pollfd { int fd; short events, revents; };
struct timespec32 { long sec, nsec; };

struct device {
    int fd, touch, keyboard;
    int min_x, max_x, min_y, max_y;
    int x, y, down, was_down;
};

static struct device devices[MAX_DEVICES];
static int device_count;

static char out[32768];
static int out_len, tty;

static void flush(void)
{
    int done = 0;
    while (done < out_len) {
        long n = sys3(SYS_write, tty, (long)(out + done), out_len - done);
        if (n <= 0)
            break;
        done += n;
    }
    out_len = 0;
}

static void put(char c)
{
    if (out_len == sizeof(out))
        flush();
    out[out_len++] = c;
}

static void puts_(const char *s)
{
    while (*s)
        put(*s++);
}

static void putn(int n)
{
    if (n >= 10)
        putn(n / 10);
    put('0' + n % 10);
}

static void at(int col, int row)
{
    puts_("\033[");
    putn(row + 1);
    put(';');
    putn(col + 1);
    put('H');
}

static int length(const char *s)
{
    int n = 0;
    while (s[n])
        n++;
    return n;
}

static int equal(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}

static int cols = 80, rows = 25;

struct button { const char *label; int left, right, top, bottom, hold_ms; };
static struct {
    int fd, enabled, width, height, font_width, font_height, bytes_per_pixel;
    unsigned line_length;
} fb;

static int inside(const struct button *b, int col, int row, int x, int y)
{
    int dx, dy;
    if (!b->label[0] || col < b->left || col >= b->right || row < b->top || row >= b->bottom)
        return 0;
    if (!fb.enabled)
        return 1;
    dx = x - b->left * fb.font_width;
    dy = y - b->top * fb.font_height;
    if (dx >= (b->right - b->left) * fb.font_width - CORNER_RADIUS)
        dx = (b->right - b->left) * fb.font_width - 1 - dx;
    if (dy >= (b->bottom - b->top) * fb.font_height - CORNER_RADIUS)
        dy = (b->bottom - b->top) * fb.font_height - 1 - dy;
    if (dx >= CORNER_RADIUS || dy >= CORNER_RADIUS)
        return 1;
    dx = 2 * dx + 1 - 2 * CORNER_RADIUS;
    dy = 2 * dy + 1 - 2 * CORNER_RADIUS;
    return dx * dx + dy * dy <= 4 * CORNER_RADIUS * CORNER_RADIUS;
}

static int fb_black(int x, int y, int count)
{
    static const char black[CORNER_RADIUS * 4];
    unsigned offset = (unsigned)y * fb.line_length + (unsigned)x * fb.bytes_per_pixel;
    int bytes = count * fb.bytes_per_pixel;
    return sys3(SYS_lseek, fb.fd, offset, 0) == (long)offset &&
           sys3(SYS_write, fb.fd, (long)black, bytes) == bytes;
}

static int round_button(const struct button *b)
{
    int row;
    int left = b->left * fb.font_width, right = b->right * fb.font_width;
    int top = b->top * fb.font_height, bottom = b->bottom * fb.font_height;
    if (!b->label[0])
        return 1;
    for (row = 0; row < CORNER_RADIUS; row++) {
        int n = 0, dy = 2 * row + 1 - 2 * CORNER_RADIUS;
        while (n < CORNER_RADIUS) {
            int dx = 2 * n + 1 - 2 * CORNER_RADIUS;
            if (dx * dx + dy * dy <= 4 * CORNER_RADIUS * CORNER_RADIUS)
                break;
            n++;
        }
        if (n && (!fb_black(left, top + row, n) ||
                  !fb_black(right - n, top + row, n) ||
                  !fb_black(left, bottom - 1 - row, n) ||
                  !fb_black(right - n, bottom - 1 - row, n)))
            return 0;
    }
    return 1;
}

static void init_framebuffer(void)
{
    struct fb_fix_screeninfo fixed;
    struct fb_var_screeninfo var;
    struct console_font_op font;
    struct vt_stat vt;
    struct fb_con2fbmap mapping;
    const char *reason = "open /dev/fb0";
    static const char prefix[] = "TOUCH: rounded corners unavailable (";
    static const char suffix[] = "); using rectangular buttons.\n";
    fb.fd = sys3(SYS_open, (long)"/dev/fb0", 2 /* O_RDWR */, 0);
    if (fb.fd < 0)
        goto unavailable;
    memset(&font, 0, sizeof(font));
    font.op = KD_FONT_OP_GET;
    font.width = font.height = 32;
    memset(&vt, 0, sizeof(vt));
    memset(&mapping, 0, sizeof(mapping));
    reason = "console font query";
    if (sys3(SYS_ioctl, tty, KDFONTOP, (long)&font) < 0)
        goto unavailable;
    reason = "active console query";
    if (sys3(SYS_ioctl, tty, VT_GETSTATE, (long)&vt) < 0)
        goto unavailable;
    mapping.console = vt.v_active;
    reason = "console framebuffer mapping";
    if (sys3(SYS_ioctl, fb.fd, FBIOGET_CON2FBMAP, (long)&mapping) < 0 ||
        mapping.framebuffer != 0)
        goto unavailable;
    reason = "framebuffer information";
    if (sys3(SYS_ioctl, fb.fd, FBIOGET_FSCREENINFO, (long)&fixed) < 0 ||
        sys3(SYS_ioctl, fb.fd, FBIOGET_VSCREENINFO, (long)&var) < 0)
        goto unavailable;
    reason = "unsupported framebuffer format";
    if (fixed.type != FB_TYPE_PACKED_PIXELS || fixed.visual != FB_VISUAL_TRUECOLOR ||
        var.nonstd || var.grayscale || var.rotate || var.xoffset || var.yoffset ||
        (var.bits_per_pixel != 16 && var.bits_per_pixel != 24 && var.bits_per_pixel != 32))
        goto unavailable;
    reason = "unsupported console geometry";
    if (!font.width || !font.height || font.width > 64 || font.height > 64 ||
        var.xres > 8192 || var.yres > 8192 ||
        (unsigned)cols * font.width > var.xres || (unsigned)rows * font.height > var.yres ||
        var.xres - (unsigned)cols * font.width >= font.width ||
        var.yres - (unsigned)rows * font.height >= font.height)
        goto unavailable;
    reason = "invalid framebuffer memory layout";
    if (fixed.line_length < var.xres * (var.bits_per_pixel / 8) ||
        fixed.smem_len > 0x7fffffff || !fixed.line_length ||
        var.yres > fixed.smem_len / fixed.line_length)
        goto unavailable;
    fb.width = var.xres;
    fb.height = var.yres;
    fb.font_width = font.width;
    fb.font_height = font.height;
    fb.bytes_per_pixel = var.bits_per_pixel / 8;
    fb.line_length = fixed.line_length;
    fb.enabled = 1;
    return;

unavailable:
    if (fb.fd >= 0)
        sys3(SYS_close, fb.fd, 0, 0);
    fb.fd = -1;
    sys3(SYS_write, 2, (long)prefix, sizeof(prefix) - 1);
    sys3(SYS_write, 2, (long)reason, length(reason));
    sys3(SYS_write, 2, (long)suffix, sizeof(suffix) - 1);
}

static void draw_button(const struct button *b, const char *color, int held_ms)
{
    int col, row, width = b->right - b->left;
    int filled = b->hold_ms ? held_ms * width / b->hold_ms : 0;
    int label_row = (b->top + b->bottom) / 2;
    int label_col = (width - length(b->label)) / 2;

    if (!b->label[0])
        return;
    for (row = b->top; row < b->bottom; row++) {
        at(b->left, row);
        puts_(row >= b->bottom - 3 && filled ? "\033[30;47m" : color);
        for (col = 0; col < width; col++) {
            char c = ' ';
            if (row >= b->bottom - 3 && filled && col == filled)
                puts_(color);
            if (row == label_row && col >= label_col && col - label_col < length(b->label))
                c = b->label[col - label_col];
            put(c);
        }
        puts_("\033[0m");
    }
}

static int draw(char **lines, int line_count, const struct button *buttons,
                 int active, int held_ms, int mark_col, int mark_row,
                 char **disks, int disk_count, const char *selected,
                 int scroll, int list_top, int list_rows,
                 int disk_button_rows, int disk_slot_rows, int clear, int tap)
{
    int i;
    static int old_mark_col = -1, old_mark_row;
    static const char error[] = "TOUCH: framebuffer write failed; using keyboard menu.\n";
    puts_("\033[0m\033[?25l");
    if (clear) {
        puts_("\033[H\033[2J");
    } else {
        at(0, 0);
        puts_("\033[K");
        if (old_mark_col >= 0) {
            at(old_mark_col, old_mark_row);
            put(' ');
        }
    }
    for (i = 0; i < line_count && i + 1 < buttons[0].top; i++) {
        at(4, i + 1);
        puts_(lines[i]);
        puts_("\033[K");
    }
    if (buttons[1].label[0]) {
        at(4, list_top - 1);
        if (disk_count)
            puts_("Tap a disk to select; swipe the list to scroll.");
        puts_("\033[K");
        for (i = 0; i < list_rows; i++) {
            int row, col;
            const char *disk = scroll + i < disk_count ? disks[scroll + i] : 0;
            int used = disk ? 11 + length(disk) : 13;
            const char *color = disk && equal(disk, selected) ? "\033[30;46m" : "\033[30;47m";
            for (row = 0; row < disk_button_rows; row++) {
                at(4, list_top + i * disk_slot_rows + row);
                puts_(color);
                if (row == disk_button_rows / 2) {
                    if (disk) {
                        puts_(equal(disk, selected) ? "[ X ] " : "[   ] ");
                        puts_("/dev/");
                        puts_(disk);
                    } else {
                        puts_("[ - ] No disk");
                    }
                    col = used;
                } else {
                    col = 0;
                }
                for (; col < cols - 8; col++)
                    put(' ');
                puts_("\033[0m");
            }
        }
    }
    draw_button(&buttons[0], tap ? "\033[1;37;42m" : "\033[1;37;41m",
                active == 0 ? held_ms : 0);
    draw_button(&buttons[1], "\033[1;37;42m", active == 1 ? held_ms : 0);
    at(4, rows - 3);
    puts_(tap ? "Tap the button to restart." :
               "Press and HOLD a button until its bar is full. Release to cancel.");
    puts_("\033[K");
    at(4, rows - 2);
    puts_(tap ? "Keyboard: press any key to restart." :
               "Keyboard: press any key for the text menu.");
    puts_("\033[K");
    if (mark_col >= 0) {
        /* Shows where the panel reports the finger, to reveal calibration errors. */
        at(mark_col, mark_row);
        puts_("\033[1;30;43m+\033[0m");
    }
    old_mark_col = mark_col;
    old_mark_row = mark_row;
    flush();
    if (fb.enabled && (!round_button(&buttons[0]) || !round_button(&buttons[1]))) {
        sys3(SYS_write, 2, (long)error, sizeof(error) - 1);
        return 0;
    }
    return 1;
}

static int now_ms(unsigned long *value)
{
    struct timespec32 t;
    if (sys3(SYS_clock_gettime, 1 /* CLOCK_MONOTONIC */, (long)&t, 0) != 0)
        return 0;
    *value = (unsigned long)t.sec * 1000 + t.nsec / 1000000;
    return 1;
}

static int has_bit(const unsigned char *bits, int n)
{
    return (bits[n / 8] >> (n % 8)) & 1;
}

static void open_devices(void)
{
    char path[] = "/dev/input/event00";
    unsigned char types[4], keys[KEY_MAX / 8 + 1], axes[ABS_MAX / 8 + 1];
    unsigned char props[INPUT_PROP_MAX / 8 + 1];
    int i;

    for (i = 0; i < MAX_DEVICES; i++) {
        struct device d;
        struct input_absinfo abs_x, abs_y;
        int n = 16;

        memset(&d, 0, sizeof(d));
        if (i >= 10)
            path[n++] = '0' + i / 10;
        path[n++] = '0' + i % 10;
        path[n] = 0;
        d.fd = sys3(SYS_open, (long)path, 04000 /* O_RDONLY | O_NONBLOCK */, 0);
        if (d.fd < 0)
            continue;
        memset(types, 0, sizeof(types));
        memset(keys, 0, sizeof(keys));
        memset(axes, 0, sizeof(axes));
        memset(props, 0, sizeof(props));
        sys3(SYS_ioctl, d.fd, EVIOCGBIT(0, sizeof(types)), (long)types);
        sys3(SYS_ioctl, d.fd, EVIOCGBIT(EV_KEY, sizeof(keys)), (long)keys);
        sys3(SYS_ioctl, d.fd, EVIOCGBIT(EV_ABS, sizeof(axes)), (long)axes);
        sys3(SYS_ioctl, d.fd, EVIOCGPROP(sizeof(props)), (long)props);

        d.keyboard = has_bit(keys, KEY_ENTER) && has_bit(keys, KEY_A);
        /* BTN_LEFT also covers QEMU's tablet; direct-touch panels may report a finger tool. */
        if (has_bit(types, EV_ABS) && has_bit(axes, ABS_X) && has_bit(axes, ABS_Y) &&
            (has_bit(keys, BTN_TOUCH) || has_bit(keys, BTN_LEFT)) &&
            (!has_bit(keys, BTN_TOOL_FINGER) || has_bit(props, INPUT_PROP_DIRECT)) &&
            sys3(SYS_ioctl, d.fd, EVIOCGABS(ABS_X), (long)&abs_x) == 0 &&
            sys3(SYS_ioctl, d.fd, EVIOCGABS(ABS_Y), (long)&abs_y) == 0 &&
            abs_x.maximum > abs_x.minimum && abs_y.maximum > abs_y.minimum) {
            d.touch = 1;
            d.min_x = abs_x.minimum;
            d.max_x = abs_x.maximum;
            d.min_y = abs_y.minimum;
            d.max_y = abs_y.maximum;
            d.x = abs_x.value;
            d.y = abs_y.value;
        }
        if (d.touch || d.keyboard)
            devices[device_count++] = d;
        else
            sys3(SYS_close, d.fd, 0, 0);
    }
}

static int have_touch(void)
{
    int i;
    for (i = 0; i < device_count; i++)
        if (devices[i].touch)
            return 1;
    return 0;
}

static int scale(int value, int min, int max, int cells)
{
    int range = max - min + 1, offset = value - min;
    if (offset < 0)
        offset = 0;
    if (offset >= range)
        offset = range - 1;
    /* Keep the product within 32 bits: there is no libgcc for 64-bit division. */
    while (range > 0xffff) {
        range >>= 1;
        offset >>= 1;
    }
    return (unsigned)offset * cells / range;
}

static int run(int argc, char **argv)
{
    struct button buttons[2];
    struct pollfd polls[MAX_DEVICES];
    struct { unsigned short row, col, x, y; } size;
    int i, attempt, active = -1, owner = -1, held = 0, shown = -1, button_height;
    int tap, reuse;
    int mark_col = -1, mark_row = 0, result = -1;
    int separator, disk_count, scroll = 0, list_top = 7, list_rows, list_height;
    int disk_button_rows = DISK_BUTTON_ROWS, disk_slot_rows;
    int list_owner = -1, list_start = 0, scroll_start = 0, list_dragged = 0;
    char **disks;
    unsigned long started = 0, current;

    if (argc < 6)
        return 64;
    tap = equal(argv[4], "tap");
    reuse = equal(argv[4], "hold-reuse");
    if (!tap && !reuse && !equal(argv[4], "hold"))
        return 64;
    for (separator = 5; separator < argc && !equal(argv[separator], "--"); separator++)
        ;
    if (separator == argc)
        return 64;
    disks = argv + separator + 1;
    disk_count = argc - separator - 1;
    if (disk_count > MAX_DISKS || (tap && (disk_count || argv[2][0])))
        return 64;
    tty = sys3(SYS_open, (long)"/dev/tty0", 1 /* O_WRONLY */, 0);
    if (tty < 0)
        return 3;

    /* The USB panel may still be enumerating. */
    for (attempt = 0; attempt < 50; attempt++) {
        struct timespec32 pause = { 0, 100000000 };
        open_devices();
        if (have_touch())
            break;
        for (i = 0; i < device_count; i++)
            sys3(SYS_close, devices[i].fd, 0, 0);
        device_count = 0;
        sys3(SYS_nanosleep, (long)&pause, 0, 0);
    }
    if (!have_touch())
        return 3;

    if (sys3(SYS_ioctl, tty, 0x5413 /* TIOCGWINSZ */, (long)&size) == 0 && size.col && size.row) {
        cols = size.col;
        rows = size.row;
    }
    buttons[0] = (struct button){ argv[1], cols * 2 / 100, cols * 48 / 100,
                                  rows * 45 / 100, rows - 5, tap ? 0 : HOLD_ACTION_MS };
    buttons[1] = (struct button){ argv[2], cols * 52 / 100, cols * 98 / 100,
                                  rows * 45 / 100, rows - 5, HOLD_EXIT_MS };
    if (buttons[1].label[0] && buttons[0].top < list_top + DISK_SLOTS * (DISK_BUTTON_ROWS + 1) - 1) {
        buttons[0].top = list_top + DISK_SLOTS * (DISK_BUTTON_ROWS + 1) - 1;
        buttons[1].top = buttons[0].top;
    }
    list_height = buttons[0].top - list_top;
    button_height = (buttons[0].bottom - buttons[0].top) / 2;
    if (button_height < 3)
        return 4;
    buttons[0].top += (buttons[0].bottom - buttons[0].top - button_height) / 2;
    buttons[0].bottom = buttons[0].top + button_height;
    buttons[1].top = buttons[0].top;
    buttons[1].bottom = buttons[0].bottom;
    disk_slot_rows = disk_button_rows + 1;
    list_rows = (list_height + 1) / disk_slot_rows;
    if (list_rows > DISK_SLOTS)
        list_rows = DISK_SLOTS;
    if (disk_count && list_rows < 1)
        return 4;
    for (i = 0; i < disk_count; i++)
        if (equal(disks[i], argv[3]) && i >= list_rows)
            scroll = i - list_rows + 1;
    init_framebuffer();
    if (!draw(argv + 5, separator - 5, buttons, active, 0, mark_col, mark_row,
              disks, disk_count, argv[3], scroll, list_top, list_rows,
              disk_button_rows, disk_slot_rows, !reuse, tap)) {
        result = 4;
        goto done;
    }

    for (i = 0; i < device_count; i++) {
        polls[i].fd = devices[i].fd;
        polls[i].events = 1 /* POLLIN */;
    }

    while (result < 0) {
        int redraw = 0;

        long polled = sys3(SYS_poll, (long)polls, device_count, active >= 0 ? 50 : -1);
        if (polled < 0 && polled != -4) {
            result = 4;
            break;
        }
        for (i = 0; i < device_count && result < 0; i++) {
            struct device *d = &devices[i];
            struct input_event event;
            long n;

            if (polls[i].revents & (8 | 16 | 32)) {
                result = 4;
                break;
            }
            while ((n = sys3(SYS_read, d->fd, (long)&event, sizeof(event))) == sizeof(event)) {
                int col, row, b, x = 0, y = 0;

                if (event.type == EV_KEY && d->keyboard && event.value == 1 &&
                    event.code < BTN_MISC && event.code != KEY_POWER) {
                    result = 2;
                    break;
                }
                if (!d->touch)
                    continue;
                if (event.type == EV_ABS && event.code == ABS_X)
                    d->x = event.value;
                else if (event.type == EV_ABS && event.code == ABS_Y)
                    d->y = event.value;
                else if (event.type == EV_KEY &&
                         (event.code == BTN_TOUCH || event.code == BTN_LEFT))
                    d->down = event.value != 0;
                else if (event.type == EV_SYN && event.code == SYN_DROPPED) {
                    result = 4;
                    break;
                }
                if (event.type != EV_SYN || event.code != SYN_REPORT)
                    continue;

                if (fb.enabled) {
                    x = scale(d->x, d->min_x, d->max_x, fb.width);
                    y = scale(d->y, d->min_y, d->max_y, fb.height);
                    col = x / fb.font_width;
                    row = y / fb.font_height;
                    if (col >= cols)
                        col = cols - 1;
                    if (row >= rows)
                        row = rows - 1;
                } else {
                    col = scale(d->x, d->min_x, d->max_x, cols);
                    row = scale(d->y, d->min_y, d->max_y, rows);
                }
                if (d->down && !d->was_down) {
                    /* Only a new press inside a button starts a hold. */
                    if (active >= 0 || list_owner >= 0) {
                        active = -1;
                        owner = -1;
                        list_owner = -1;
                        redraw = 1;
                        d->was_down = d->down;
                        continue;
                    }
                    if (disk_count && col >= 4 && col < cols - 4 &&
                        row >= list_top && row < list_top + list_height &&
                        row < list_top + list_rows * disk_slot_rows) {
                        list_owner = i;
                        list_start = row;
                        scroll_start = scroll;
                        list_dragged = 0;
                    } else {
                        for (b = 0; b < 2; b++)
                            if (inside(&buttons[b], col, row, x, y)) {
                                active = b;
                                owner = i;
                                if (!now_ms(&started))
                                    result = 4;
                            }
                    }
                    mark_col = col;
                    mark_row = row;
                    redraw = 1;
                } else if (owner == i && active >= 0 &&
                           (!d->down || !inside(&buttons[active], col, row, x, y))) {
                    if (tap && active == 0 && !d->down &&
                        inside(&buttons[active], col, row, x, y))
                        result = 0;
                    active = -1;
                    redraw = 1;
                }
                if (list_owner == i) {
                    if (d->down && row != list_start) {
                        int max_scroll = disk_count > list_rows ? disk_count - list_rows : 0;
                        int next = scroll_start + (list_start - row) / disk_slot_rows;
                        list_dragged = 1;
                        if (next < 0)
                            next = 0;
                        if (next > max_scroll)
                            next = max_scroll;
                        if (next != scroll) {
                            scroll = next;
                            redraw = 1;
                        }
                    } else if (!d->down) {
                        int offset = row - list_top;
                        int index = scroll + offset / disk_slot_rows;
                        if (!list_dragged && col >= 4 && col < cols - 4 &&
                            offset >= 0 && offset < list_height &&
                            offset < list_rows * disk_slot_rows &&
                            offset % disk_slot_rows < disk_button_rows &&
                            index >= 0 && index < disk_count)
                            result = 20 + index;
                        list_owner = -1;
                    }
                }
                if (d->down && (col != mark_col || row != mark_row)) {
                    mark_col = col;
                    mark_row = row;
                    redraw = 1;
                }
                d->was_down = d->down;
            }
            if (n != -11 && n != -4 && n != sizeof(event))
                result = 4;
        }
        if (active >= 0 && !now_ms(&current)) {
            result = 4;
            break;
        }
        held = active >= 0 ? (int)(current - started) : 0;
        if (result < 0 && active >= 0 && buttons[active].hold_ms &&
            held >= buttons[active].hold_ms)
            result = active == 0 ? 0 : 10;
        if (held / 100 != shown && !redraw && result < 0 && active >= 0 && !tap) {
            draw_button(&buttons[active], active == 0 && !tap ?
                        "\033[1;37;41m" : "\033[1;37;42m", held);
            flush();
            if (fb.enabled && !round_button(&buttons[active])) {
                static const char error[] = "TOUCH: framebuffer write failed; using keyboard menu.\n";
                sys3(SYS_write, 2, (long)error, sizeof(error) - 1);
                result = 4;
            }
        }
        if (held / 100 != shown)
            shown = held / 100;
        if (redraw && result < 0 &&
            !draw(argv + 5, separator - 5, buttons, active, held, mark_col, mark_row,
                  disks, disk_count, argv[3], scroll, list_top, list_rows,
                  disk_button_rows, disk_slot_rows, 0, tap))
            result = 4;
    }

done:
    if (result >= 20 && result < 20 + disk_count) {
        puts_("\033[0m");
        at(0, 0);
        puts_("\033[K");
    } else {
        puts_("\033[0m\033[H\033[2J\033[?25h");
    }
    flush();
    /* Drop keystrokes queued on the console so the text menu does not read them. */
    sys3(SYS_ioctl, 0, 0x540B /* TCFLSH */, 0 /* TCIFLUSH */);
    return result;
}

__attribute__((used)) static void start_c(long *stack)
{
    sys3(SYS_exit, run(stack[0], (char **)(stack + 1)), 0, 0);
}

__asm__(".globl _start\n"
        "_start:\n"
        "  xor %ebp, %ebp\n"
        "  mov %esp, %eax\n"
        "  and $-16, %esp\n"
        "  sub $12, %esp\n"
        "  push %eax\n"
        "  call start_c\n");
