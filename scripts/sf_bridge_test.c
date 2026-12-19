// Command-line check of the bridge: scripts/test-bridge.sh builds and runs it.
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include "sf_bridge.h"

static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static int uciok, readyok, bestmoves, infos;
static char best[64], mate_info[256];

static void on_line(const char* l, void* ctx) {
    (void)ctx;
    pthread_mutex_lock(&m);
    if (!strcmp(l, "uciok")) uciok++;
    else if (!strcmp(l, "readyok")) readyok++;
    else if (!strncmp(l, "bestmove ", 9)) { bestmoves++; sscanf(l + 9, "%63s", best); }
    else if (!strncmp(l, "info depth", 10) && strstr(l, "score mate")) { infos++; strncpy(mate_info, l, 255); }
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&m);
}

static int wait_for(int* counter, int want, int secs) {
    pthread_mutex_lock(&m);
    for (int i = 0; i < secs * 10 && *counter < want; i++) { pthread_mutex_unlock(&m); usleep(100000); pthread_mutex_lock(&m); }
    int ok = *counter >= want;
    pthread_mutex_unlock(&m);
    return ok;
}

int main(int argc, char** argv) {
    const char* net = argc > 1 ? argv[1] : "";
    if (sf_start(on_line, NULL)) { puts("FAIL start"); return 1; }
    sf_send("uci");
    if (!wait_for(&uciok, 1, 10)) { puts("FAIL uciok"); return 1; }
    char cmd[1024];
    if (*net) { snprintf(cmd, sizeof cmd, "setoption name EvalFile value %s", net); sf_send(cmd); }
    sf_send("setoption name Threads value 2"); sf_send("setoption name Hash value 16"); sf_send("isready");
    if (!wait_for(&readyok, 1, 20)) { puts("FAIL readyok"); return 1; }
    sf_send("position fen 6k1/5ppp/8/8/8/8/8/R3K3 w Q - 0 1"); sf_send("go movetime 500");
    if (!wait_for(&bestmoves, 1, 20)) { puts("FAIL bestmove"); return 1; }
    printf("best=%s info=%s\n", best, mate_info);
    int ok = !strcmp(best, "a1a8");
    // a second search, stopped while running
    sf_send("position startpos"); sf_send("go infinite"); usleep(300000); sf_send("stop");
    if (!wait_for(&bestmoves, 2, 10)) { puts("FAIL stop"); return 1; }
    sf_shutdown(); sf_shutdown();
    // the engine can be started again after a shutdown
    uciok = 0; if (sf_start(on_line, NULL)) { puts("FAIL restart"); return 1; }
    sf_send("uci"); if (!wait_for(&uciok, 1, 10)) { puts("FAIL restart uciok"); return 1; }
    sf_shutdown();
    puts(ok ? "BRIDGE OK" : "FAIL wrong move");
    return ok ? 0 : 1;
}
