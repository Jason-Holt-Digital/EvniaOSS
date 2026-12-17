#include "CDisplay.h"
#include <signal.h>

static volatile sig_atomic_t stopped;

static void stop(int number) {
    stopped = number;
}

bool watchForInterruption(void) {
    return signal(SIGINT, stop) != SIG_ERR && signal(SIGTERM, stop) != SIG_ERR
        && signal(SIGHUP, stop) != SIG_ERR && signal(SIGQUIT, stop) != SIG_ERR
        && signal(SIGPIPE, stop) != SIG_ERR;
}

bool interrupted(void) {
    return stopped != 0;
}
