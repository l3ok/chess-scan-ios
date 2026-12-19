// In-process Stockfish for iOS (and any host that can link it): UCI text in, UCI text out.
#ifndef SF_BRIDGE_H
#define SF_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/// Called on the engine's thread for every line Stockfish prints (without the newline); the string is only valid during the call.
typedef void (*sf_line_callback)(const char* line, void* context);

/// Starts the engine thread (it prints its banner and then waits for commands). Returns 0 on success.
int sf_start(sf_line_callback callback, void* context);

/// Queues one UCI command (no newline needed). Safe to call from any thread.
void sf_send(const char* command);

/// Sends `quit`, waits for the engine thread to end and releases everything. Safe to call twice.
void sf_shutdown(void);

#ifdef __cplusplus
}
#endif
#endif
