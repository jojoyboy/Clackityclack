#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

static void print_usage(void) {
    printf("Clackity Two-Way CLI Controller\n");
    printf("Usage: clack <command> [arguments]\n\n");
    printf("Commands:\n");
    printf("  status                   Print live JSON status (active pack, volume, WPM, devices)\n");
    printf("  ls | list                List all installed keyboard & mouse packs + synthesized profiles\n");
    printf("  enable | unmute          Enable keyboard sounds\n");
    printf("  disable | mute           Mute keyboard sounds\n");
    printf("  toggle                   Toggle audio mute\n");
    printf("  set-enabled <true|false> Set enabled state\n");
    printf("  set-soundpack <name|id>  Switch keyboard soundpack or synthesized switch\n");
    printf("  switch <name|id>         Alias for set-soundpack\n");
    printf("  set-mousepack <name|id>  Switch independent mouse soundpack or profile\n");
    printf("  mouse <name|id>          Alias for set-mousepack\n");
    printf("  volume <0-100>           Set master audio volume\n");
    printf("  pitch <0-20>             Set random pitch variation percentage\n");
    printf("  spatial <0-200>          Set stereo spatial width percentage\n");
    printf("  devices                  List audio output devices\n");
    printf("  device <name|default>    Select audio output device\n");
    printf("  latency <tier>           Set audio latency (ultra | low | balanced | power)\n");
    printf("  key-repeats <on|off>     Allow or ignore held key repeats\n");
    printf("  clean [on|off|toggle]    Toggle Keyboard Cleaning Mode (locks keys)\n");
    printf("  headphone-only [on|off]  Toggle Headphone-Only Mode\n");
    printf("  music-aware [on|off]     Toggle Music Aware Auto-Mute\n");
    printf("  haptics <mode>           Set trackpad haptics (subtle | crisp | heavy | on | off)\n");
    printf("  typewriter [on|off]      Toggle vintage typewriter mechanics\n");
    printf("  gaming [on|off|toggle]   Toggle Gaming Mode\n");
    printf("  profile <on|off|set ...> Configure app-specific auto-switching\n");
    printf("  settings                 Open Clackity settings window\n");
}

static int send_socket_command(const char *payload) {
    const char *home = getenv("HOME");
    if (!home) return -1;

    char sock_path[1024];
    snprintf(sock_path, sizeof(sock_path), "%s/Library/Application Support/Clackity/clackity.sock", home);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) {
        close(fd);
        return -1;
    }
    strlcpy(addr.sun_path, sock_path, sizeof(addr.sun_path));

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return -1;
    }

    size_t len = strlen(payload);
    if (write(fd, payload, len) < 0 || write(fd, "\n", 1) < 0) {
        close(fd);
        return -1;
    }

    char buf[4096];
    ssize_t n;
    while ((n = read(fd, buf, sizeof(buf) - 1)) > 0) {
        buf[n] = '\0';
        fputs(buf, stdout);
    }
    close(fd);
    return 0;
}

static void join_args(int start, int argc, char **argv, char *out, size_t out_sz) {
    out[0] = '\0';
    for (int i = start; i < argc; i++) {
        if (i > start) strlcat(out, " ", out_sz);
        strlcat(out, argv[i], out_sz);
    }
}

int main(int argc, char **argv) {
    if (argc < 2 || strcmp(argv[1], "help") == 0 || strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0) {
        print_usage();
        return 0;
    }

    const char *cmd = argv[1];
    char payload[4096];
    char arg1[2048] = "";
    char arg2[1024] = "";

    if (strcmp(cmd, "profile") == 0 && argc >= 4 && strcmp(argv[2], "set") == 0) {
        strlcpy(arg1, argv[3], sizeof(arg1));
        if (argc >= 5) join_args(4, argc, argv, arg2, sizeof(arg2));
        snprintf(payload, sizeof(payload), "profile\t%s\t%s", arg1, arg2);
    } else if (strcmp(cmd, "profile") == 0 && argc >= 3) {
        snprintf(payload, sizeof(payload), "profile\t%s", argv[2]);
    } else {
        if (argc >= 3) join_args(2, argc, argv, arg1, sizeof(arg1));
        if (arg1[0] != '\0') {
            snprintf(payload, sizeof(payload), "%s\t%s", cmd, arg1);
        } else {
            snprintf(payload, sizeof(payload), "%s", cmd);
        }
    }

    if (send_socket_command(payload) == 0) {
        return 0;
    }

    // Fallback when Clackity is not running yet for URL-supported commands
    if (strcmp(cmd, "status") == 0 || strcmp(cmd, "ls") == 0 || strcmp(cmd, "list") == 0) {
        fprintf(stderr, "Clackity is not running (no active IPC socket).\n");
        return 1;
    }

    char url[4096];
    if (strcmp(cmd, "settings") == 0) {
        snprintf(url, sizeof(url), "clackity://settings");
    } else if (strcmp(cmd, "mute") == 0 || strcmp(cmd, "disable") == 0) {
        snprintf(url, sizeof(url), "clackity://mute");
    } else if (strcmp(cmd, "unmute") == 0 || strcmp(cmd, "enable") == 0) {
        snprintf(url, sizeof(url), "clackity://unmute");
    } else if (strcmp(cmd, "toggle") == 0) {
        snprintf(url, sizeof(url), "clackity://toggle");
    } else {
        fprintf(stderr, "Clackity is not running. Launch Clackity.app first.\n");
        return 1;
    }

    execl("/usr/bin/open", "open", "-g", url, (char *)NULL);
    return 1;
}
