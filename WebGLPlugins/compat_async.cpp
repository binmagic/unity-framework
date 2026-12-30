/*
 * Production-compatible async manager for the xLua DLL.
 *
 * Mirrors the C++ AsyncMgrImpl singleton reconstructed from the production
 * library (lua-base/luabase.cpp and AsyncMgr.cpp): a worker thread queue and
 * a main-thread queue driven by AsyncUpdate, plus the rg_async Lua table
 * registered by luaopen_native.
 */

#define LUA_LIB 1

extern "C" {
#include "lua.h"
#include "lauxlib.h"
}

#include "compat_internal.h"

#include <condition_variable>
#include <cstdio>
#include <deque>
#include <functional>
#include <mutex>
#if !defined(__EMSCRIPTEN__)
#include <thread>
#endif
#include <utility>

#if defined(_WIN32)
# define XLUA_COMPAT_EXPORT __declspec(dllexport)
#elif defined(__GNUC__) && (defined(__unix__) || defined(__APPLE__))
# define XLUA_COMPAT_EXPORT __attribute__((visibility("default")))
#else
# define XLUA_COMPAT_EXPORT
#endif

#if defined(__EMSCRIPTEN__)
/*
 * WebGL / Emscripten has no pthread support in this build (ProjectSettings
 * webGLThreadsSupport = 0). std::thread compiles but aborts at runtime
 * ("native code called abort()"), so keep the same AsyncMgrImpl surface
 * with a single-threaded implementation: Init/Uninit only toggle state,
 * RunInThread runs the task inline, and the main queue is drained by
 * LoopInMain from AsyncUpdate just like the threaded build.
 */
class AsyncMgrImpl {
public:
    static AsyncMgrImpl* instance()
    {
        static AsyncMgrImpl mgr;
        return &mgr;
    }

    void Init()
    {
        if (m_started)
            return;
        xlua_compat_log_info("AsyncMgrImpl::Init - begin!");
        m_started = true;
    }

    void Uninit()
    {
        xlua_compat_log_info("AsyncMgrImpl::Uninit - begin!");
        if (!m_started) {
            xlua_compat_log_info("AsyncMgrImpl::Uninit - not run!");
            return;
        }
        m_mainQueue.clear();
        m_threadQueue.clear();
        m_started = false;
        xlua_compat_log_info("AsyncMgrImpl::Uninit - ok!");
    }

    void LoopInMain()
    {
        std::deque<std::function<void()> > pending;
        if (!m_started)
            return;
        pending.swap(m_mainQueue);
        for (size_t i = 0; i < pending.size(); ++i) {
            try {
                if (pending[i])
                    pending[i]();
            } catch (...) {
                xlua_compat_log_error("LoopInMain - exception!");
            }
        }
    }

    void RunInThread(const std::function<void()> &fn)
    {
        if (!m_started || !fn)
            return;
        /* No worker thread: run inline on the caller (main) thread. */
        try {
            fn();
        } catch (...) {
            xlua_compat_log_error("LoopInThread - exception!");
        }
    }

    void RunInNextFrame(const std::function<void()> &fn)
    {
        if (m_started)
            m_mainQueue.push_back(fn);
    }

private:
    AsyncMgrImpl() : m_started(false) {}
    ~AsyncMgrImpl() { m_started = false; }

    AsyncMgrImpl(const AsyncMgrImpl &);
    AsyncMgrImpl &operator=(const AsyncMgrImpl &);

    std::deque<std::function<void()> > m_threadQueue;
    std::deque<std::function<void()> > m_mainQueue;
    bool m_started;
};
#else
class AsyncMgrImpl {
public:
    static AsyncMgrImpl* instance()
    {
        static AsyncMgrImpl mgr;
        return &mgr;
    }

    void Init()
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_started)
            return;
        xlua_compat_log_info("AsyncMgrImpl::Init - begin!");
        m_stop = false;
        m_started = true;
        m_thread = std::thread(&AsyncMgrImpl::LoopInThread, this);
    }

    void Uninit()
    {
        xlua_compat_log_info("AsyncMgrImpl::Uninit - begin!");
        std::thread worker;
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_started) {
                xlua_compat_log_info("AsyncMgrImpl::Uninit - not run!");
                return;
            }
            m_stop = true;
            m_cv.notify_all();
            worker = std::move(m_thread);
            m_started = false;
        }
        try {
            if (worker.joinable())
                worker.join();
        } catch (...) {
            xlua_compat_log_error("AsyncMgrImpl::Uninit - error!");
            return;
        }
        xlua_compat_log_info("AsyncMgrImpl::Uninit - ok!");
    }

    void LoopInMain()
    {
        std::deque<std::function<void()> > pending;
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            if (!m_started)
                return;
            pending.swap(m_mainQueue);
        }
        for (size_t i = 0; i < pending.size(); ++i) {
            try {
                if (pending[i])
                    pending[i]();
            } catch (...) {
                xlua_compat_log_error("LoopInMain - exception!");
            }
        }
    }

    void RunInThread(const std::function<void()> &fn)
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_started)
            m_threadQueue.push_back(fn);
    }

    void RunInNextFrame(const std::function<void()> &fn)
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_started)
            m_mainQueue.push_back(fn);
    }

private:
    AsyncMgrImpl() : m_started(false), m_stop(false) {}
    ~AsyncMgrImpl()
    {
        /* Avoid calling the host logger during DLL/process teardown; the
         * production singleton does not log from its destructor either. */
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_started) {
            m_stop = true;
            m_cv.notify_all();
            if (m_thread.joinable())
                m_thread.detach();
            m_started = false;
        }
    }

    void LoopInThread()
    {
        for (;;) {
            std::function<void()> fn;
            {
                std::unique_lock<std::mutex> lock(m_mutex);
                m_cv.wait(lock, [this]() { return m_stop || !m_threadQueue.empty(); });
                if (m_threadQueue.empty()) {
                    if (m_stop)
                        break;
                    continue;
                }
                fn = std::move(m_threadQueue.front());
                m_threadQueue.pop_front();
            }
            try {
                if (fn)
                    fn();
            } catch (...) {
                xlua_compat_log_error("LoopInThread - exception!");
            }
        }
        /* Production writes this line directly to stdout, not UnityLogger. */
        std::puts("LoopInThread over!");
    }

    AsyncMgrImpl(const AsyncMgrImpl &);
    AsyncMgrImpl &operator=(const AsyncMgrImpl &);

    std::mutex m_mutex;
    std::condition_variable m_cv;
    std::thread m_thread;
    std::deque<std::function<void()> > m_threadQueue;
    std::deque<std::function<void()> > m_mainQueue;
    bool m_started;
    bool m_stop;
};
#endif /* __EMSCRIPTEN__ */

extern "C" {

XLUA_COMPAT_EXPORT int AsyncInit(void)
{
    AsyncMgrImpl::instance()->Init();
    return 0;
}

XLUA_COMPAT_EXPORT int AsyncUninit(void)
{
    AsyncMgrImpl::instance()->Uninit();
    return 0;
}

XLUA_COMPAT_EXPORT int AsyncUpdate(float dt)
{
    (void)dt;
    AsyncMgrImpl::instance()->LoopInMain();
    return 0;
}

static int async_init_lua(lua_State *L)
{
    (void)L;
    AsyncMgrImpl::instance()->Init();
    return 0;
}

static int async_uninit_lua(lua_State *L)
{
    (void)L;
    AsyncMgrImpl::instance()->Uninit();
    return 0;
}

static int async_update_lua(lua_State *L)
{
    float dt = (float)luaL_optnumber(L, 1, 0.0);
    AsyncMgrImpl::instance()->LoopInMain();
    (void)dt;
    return 0;
}

static const luaL_Reg async_methods[] = {
    {"Async_Init", async_init_lua},
    {"Async_Uninit", async_uninit_lua},
    {"Async_Update", async_update_lua},
    {NULL, NULL}
};

void xlua_compat_open_async(lua_State *L)
{
    lua_createtable(L, 0, 5);
    luaL_setfuncs(L, async_methods, 0);
    lua_pushliteral(L, "Async");
    lua_setfield(L, -2, "_NAME");
    lua_pushliteral(L, "1");
    lua_setfield(L, -2, "_VERSION");
    lua_setglobal(L, "rg_async");
}

} /* extern "C" */
