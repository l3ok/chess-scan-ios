// Runs Stockfish's UCI loop on its own thread with std::cin / std::cout replaced by in-memory streams.
#include "sf_bridge.h"

#include <condition_variable>
#include <deque>
#include <iostream>
#include <mutex>
#include <streambuf>
#include <string>

#include <pthread.h>

// Stockfish's own main() becomes an ordinary function we can start on a thread.
#define main stockfish_main
#include "main.cpp"
#undef main

namespace {

/// std::cin replacement: blocks until a command is queued.
class CommandBuf : public std::streambuf {
   public:
    void push(const std::string& line) {
        std::lock_guard<std::mutex> g(m_);
        queue_.push_back(line + "\n");
        cv_.notify_one();
    }
    void close() {
        std::lock_guard<std::mutex> g(m_);
        closed_ = true;
        cv_.notify_all();
    }

   protected:
    int_type underflow() override {
        std::unique_lock<std::mutex> l(m_);
        cv_.wait(l, [&] { return !queue_.empty() || closed_; });
        if (queue_.empty()) return traits_type::eof();
        current_ = std::move(queue_.front());
        queue_.pop_front();
        setg(&current_[0], &current_[0], &current_[0] + current_.size());
        return traits_type::to_int_type(*gptr());
    }

   private:
    std::mutex              m_;
    std::condition_variable cv_;
    std::deque<std::string> queue_;
    std::string             current_;
    bool                    closed_ = false;
};

/// std::cout replacement: hands every complete line to the callback.
class LineBuf : public std::streambuf {
   public:
    LineBuf(sf_line_callback cb, void* ctx) : cb_(cb), ctx_(ctx) {}

   protected:
    int_type overflow(int_type c) override {
        if (c == traits_type::eof()) return traits_type::not_eof(c);
        if (c == '\n') {
            if (!line_.empty() && line_.back() == '\r') line_.pop_back();
            cb_(line_.c_str(), ctx_);
            line_.clear();
        } else
            line_.push_back(static_cast<char>(c));
        return c;
    }
    std::streamsize xsputn(const char* s, std::streamsize n) override {
        for (std::streamsize i = 0; i < n; ++i) overflow(traits_type::to_int_type(s[i]));
        return n;
    }

   private:
    sf_line_callback cb_;
    void*            ctx_;
    std::string      line_;
};

std::mutex       g_lock;
CommandBuf*      g_in  = nullptr;
LineBuf*         g_out = nullptr;
pthread_t        g_thread;
bool             g_running = false;
std::streambuf*  g_oldIn  = nullptr;
std::streambuf*  g_oldOut = nullptr;

void* engine_thread(void*) {
    char  name[]  = "stockfish";
    char* argv[]  = {name, nullptr};
    stockfish_main(1, argv);
    return nullptr;
}

}  // namespace

extern "C" int sf_start(sf_line_callback callback, void* context) {
    std::lock_guard<std::mutex> g(g_lock);
    if (g_running) return 1;
    g_in    = new CommandBuf();
    g_out   = new LineBuf(callback, context);
    g_oldIn = std::cin.rdbuf(g_in);
    g_oldOut = std::cout.rdbuf(g_out);
    std::cin.tie(nullptr);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 8u * 1024 * 1024);   // the default secondary-thread stack on Apple platforms is only 512 KB
    int rc = pthread_create(&g_thread, &attr, engine_thread, nullptr);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        std::cin.rdbuf(g_oldIn);
        std::cout.rdbuf(g_oldOut);
        delete g_in;  delete g_out;  g_in = nullptr;  g_out = nullptr;
        return rc;
    }
    g_running = true;
    return 0;
}

extern "C" void sf_send(const char* command) {
    std::lock_guard<std::mutex> g(g_lock);
    if (g_running && command) g_in->push(command);
}

extern "C" void sf_shutdown() {
    {
        std::lock_guard<std::mutex> g(g_lock);
        if (!g_running) return;
        g_in->push("quit");
        g_in->close();
    }
    pthread_join(g_thread, nullptr);
    std::lock_guard<std::mutex> g(g_lock);
    std::cin.rdbuf(g_oldIn);
    std::cout.rdbuf(g_oldOut);
    delete g_in;  delete g_out;  g_in = nullptr;  g_out = nullptr;
    g_running = false;
}
