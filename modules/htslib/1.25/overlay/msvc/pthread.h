/* <pthread.h>, which MSVC's library lacks: the POSIX threads calls upstream makes, on Win32. */
#ifndef HTSLIB_MSVC_PTHREAD_H
#define HTSLIB_MSVC_PTHREAD_H

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <errno.h>
#include <process.h>
#include <signal.h>
#include <stdlib.h>
#include <time.h>

typedef struct hts_pthread {
    HANDLE handle;
    void *(*start)(void *);
    void *arg;
    void *result;
    /* A thread pthread_create didn't start, given an identity by pthread_self. */
    int adopted;
} *pthread_t;

typedef struct {
    size_t stacksize;
} pthread_attr_t;

/* Initialised on first use, so PTHREAD_MUTEX_INITIALIZER can be a constant. A critical section is
 * recursive, which serves both mutex types. */
typedef struct {
    INIT_ONCE once;
    CRITICAL_SECTION cs;
} pthread_mutex_t;

typedef struct {
    int type;
} pthread_mutexattr_t;

typedef CONDITION_VARIABLE pthread_cond_t;
typedef int pthread_condattr_t;
typedef INIT_ONCE pthread_once_t;
typedef DWORD pthread_key_t;

#define PTHREAD_MUTEX_INITIALIZER {INIT_ONCE_STATIC_INIT}
#define PTHREAD_ONCE_INIT INIT_ONCE_STATIC_INIT
#define PTHREAD_MUTEX_NORMAL 0
#define PTHREAD_MUTEX_RECURSIVE 1
#define PTHREAD_MUTEX_DEFAULT PTHREAD_MUTEX_NORMAL

/* selectany: one slot for the whole program, whichever translation unit allocates it. */
__declspec(selectany) INIT_ONCE hts_pthread_self_once = INIT_ONCE_STATIC_INIT;
__declspec(selectany) DWORD hts_pthread_self_slot = FLS_OUT_OF_INDEXES;

static __inline void WINAPI hts_pthread_release(void *self) {
    if (self != NULL && ((pthread_t)self)->adopted) free(self);
}

static __inline BOOL CALLBACK hts_pthread_alloc_slot(PINIT_ONCE once, PVOID param, PVOID *context) {
    (void)once;
    (void)param;
    (void)context;
    hts_pthread_self_slot = FlsAlloc(hts_pthread_release);
    return TRUE;
}

static __inline DWORD hts_pthread_slot(void) {
    InitOnceExecuteOnce(&hts_pthread_self_once, hts_pthread_alloc_slot, NULL, NULL);
    return hts_pthread_self_slot;
}

static __inline pthread_t pthread_self(void) {
    DWORD slot = hts_pthread_slot();
    pthread_t self = (pthread_t)FlsGetValue(slot);
    if (self == NULL && (self = (pthread_t)calloc(1, sizeof(*self))) != NULL) {
        self->adopted = 1;
        if (!FlsSetValue(slot, self)) {
            free(self);
            self = NULL;
        }
    }
    return self;
}

static __inline int pthread_equal(pthread_t a, pthread_t b) {
    return a == b;
}

static __inline unsigned __stdcall hts_pthread_start(void *thread) {
    pthread_t self = (pthread_t)thread;
    FlsSetValue(hts_pthread_slot(), self);
    self->result = self->start(self->arg);
    return 0;
}

static __inline int pthread_attr_init(pthread_attr_t *attr) {
    attr->stacksize = 0;
    return 0;
}

static __inline int pthread_attr_destroy(pthread_attr_t *attr) {
    (void)attr;
    return 0;
}

/* 0 stands for the executable's default, as in MinGW's winpthreads. */
static __inline int pthread_attr_getstacksize(const pthread_attr_t *attr, size_t *stacksize) {
    *stacksize = attr->stacksize;
    return 0;
}

static __inline int pthread_attr_setstacksize(pthread_attr_t *attr, size_t stacksize) {
    attr->stacksize = stacksize;
    return 0;
}

static __inline int pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*start)(void *),
                                   void *arg) {
    pthread_t t = (pthread_t)calloc(1, sizeof(*t));
    if (t == NULL) return EAGAIN;
    t->start = start;
    t->arg = arg;
    /* Suspended until *thread is set, which the new thread may read at once. */
    t->handle = (HANDLE)_beginthreadex(NULL, attr != NULL ? (unsigned)attr->stacksize : 0, hts_pthread_start, t,
                                       CREATE_SUSPENDED | STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
    if (t->handle == NULL) {
        free(t);
        return EAGAIN;
    }
    *thread = t;
    ResumeThread(t->handle);
    return 0;
}

static __inline int pthread_join(pthread_t thread, void **result) {
    if (WaitForSingleObject(thread->handle, INFINITE) != WAIT_OBJECT_0) return EINVAL;
    CloseHandle(thread->handle);
    if (result != NULL) *result = thread->result;
    free(thread);
    return 0;
}

static __inline __declspec(noreturn) void pthread_exit(void *result) {
    pthread_t self = pthread_self();
    if (self != NULL) self->result = result;
    _endthreadex(0);
}

/* Win32 has no signal for one thread: the signal goes to the process, where an unhandled SIGINT
 * ends it, as upstream's hts_tpool_kill() expects. */
static __inline int pthread_kill(pthread_t thread, int sig) {
    (void)thread;
    if (sig == 0) return 0;
    return raise(sig) == 0 ? 0 : EINVAL;
}

static __inline BOOL CALLBACK hts_pthread_init_cs(PINIT_ONCE once, PVOID cs, PVOID *context) {
    (void)once;
    (void)context;
    InitializeCriticalSection((CRITICAL_SECTION *)cs);
    return TRUE;
}

static __inline CRITICAL_SECTION *hts_pthread_cs(pthread_mutex_t *mutex) {
    InitOnceExecuteOnce(&mutex->once, hts_pthread_init_cs, &mutex->cs, NULL);
    return &mutex->cs;
}

static __inline int pthread_mutexattr_init(pthread_mutexattr_t *attr) {
    attr->type = PTHREAD_MUTEX_DEFAULT;
    return 0;
}

static __inline int pthread_mutexattr_destroy(pthread_mutexattr_t *attr) {
    (void)attr;
    return 0;
}

static __inline int pthread_mutexattr_settype(pthread_mutexattr_t *attr, int type) {
    attr->type = type;
    return 0;
}

static __inline int pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attr) {
    (void)attr;
    InitOnceInitialize(&mutex->once);
    hts_pthread_cs(mutex);
    return 0;
}

static __inline int pthread_mutex_destroy(pthread_mutex_t *mutex) {
    DeleteCriticalSection(hts_pthread_cs(mutex));
    return 0;
}

static __inline int pthread_mutex_lock(pthread_mutex_t *mutex) {
    EnterCriticalSection(hts_pthread_cs(mutex));
    return 0;
}

static __inline int pthread_mutex_trylock(pthread_mutex_t *mutex) {
    return TryEnterCriticalSection(hts_pthread_cs(mutex)) ? 0 : EBUSY;
}

static __inline int pthread_mutex_unlock(pthread_mutex_t *mutex) {
    LeaveCriticalSection(&mutex->cs);
    return 0;
}

static __inline int pthread_cond_init(pthread_cond_t *cond, const pthread_condattr_t *attr) {
    (void)attr;
    InitializeConditionVariable(cond);
    return 0;
}

static __inline int pthread_cond_destroy(pthread_cond_t *cond) {
    (void)cond;
    return 0;
}

static __inline int pthread_cond_signal(pthread_cond_t *cond) {
    WakeConditionVariable(cond);
    return 0;
}

static __inline int pthread_cond_broadcast(pthread_cond_t *cond) {
    WakeAllConditionVariable(cond);
    return 0;
}

static __inline int pthread_cond_wait(pthread_cond_t *cond, pthread_mutex_t *mutex) {
    return SleepConditionVariableCS(cond, hts_pthread_cs(mutex), INFINITE) ? 0 : EINVAL;
}

/* abstime is on the realtime clock, which is timespec_get's TIME_UTC. */
static __inline int pthread_cond_timedwait(pthread_cond_t *cond, pthread_mutex_t *mutex,
                                           const struct timespec *abstime) {
    struct timespec now;
    long long ns = 0, ms;
    if (timespec_get(&now, TIME_UTC))
        ns = (abstime->tv_sec - now.tv_sec) * 1000000000LL + (abstime->tv_nsec - now.tv_nsec);
    ms = ns > 0 ? (ns + 999999) / 1000000 : 0;
    if (ms >= INFINITE) ms = INFINITE - 1;
    if (SleepConditionVariableCS(cond, hts_pthread_cs(mutex), (DWORD)ms)) return 0;
    return GetLastError() == ERROR_TIMEOUT ? ETIMEDOUT : EINVAL;
}

static __inline BOOL CALLBACK hts_pthread_run_once(PINIT_ONCE once, PVOID routine, PVOID *context) {
    (void)once;
    (void)context;
    ((void (*)(void))routine)();
    return TRUE;
}

static __inline int pthread_once(pthread_once_t *once, void (*routine)(void)) {
    InitOnceExecuteOnce(once, hts_pthread_run_once, (PVOID)routine, NULL);
    return 0;
}

/* Fibre-local storage calls the destructor at thread exit, as POSIX does for a key. Casting it is
 * safe where Windows has one calling convention: x64 and ARM64. */
static __inline int pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    DWORD index = FlsAlloc((PFLS_CALLBACK_FUNCTION)destructor);
    if (index == FLS_OUT_OF_INDEXES) return EAGAIN;
    *key = index;
    return 0;
}

static __inline void *pthread_getspecific(pthread_key_t key) {
    return FlsGetValue(key);
}

static __inline int pthread_setspecific(pthread_key_t key, const void *value) {
    return FlsSetValue(key, (PVOID)value) ? 0 : EINVAL;
}

#endif
