/*
 * Replacement for libc++abi's __cxa_guard_* on Orbis.
 *
 * The prebuilt OpenOrbis libc++abi identifies the thread that is running a
 * function-local initialized through PlatformThreadID(), which issues the
 * Linux gettid syscall.  On Orbis that call does not return a stable per-thread
 * id, so two threads racing the same guard are mistaken for recursive
 * initialization of the same thread and __cxa_guard_acquire() aborts.
 *
 * This implementation follows the Itanium C++ ABI guard layout (byte 0:
 * initialized, byte 1: initialization in progress) but does not need a thread
 * id: one process-wide mutex and condition variable serialize the guard state
 * transitions.  It is compiled for the PS4 target by
 * scripts/patch-libcxx-guard.py and replaces the cxa_guard.cpp.o member of the
 * prebuilt static C++ archives.
 */

#include <pthread.h>
#include <stdint.h>

static pthread_mutex_t ps4_guard_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ps4_guard_cond = PTHREAD_COND_INITIALIZER;

int __cxa_guard_acquire(uint64_t* guard_object)
{
  unsigned char* g = (unsigned char*)guard_object;
  if (__atomic_load_n(&g[0], __ATOMIC_ACQUIRE) != 0)
    return 0;

  pthread_mutex_lock(&ps4_guard_mutex);
  for (;;)
  {
    if (__atomic_load_n(&g[0], __ATOMIC_ACQUIRE) != 0)
    {
      pthread_mutex_unlock(&ps4_guard_mutex);
      return 0;
    }
    if (g[1] == 0)
    {
      g[1] = 1;
      pthread_mutex_unlock(&ps4_guard_mutex);
      return 1;
    }
    pthread_cond_wait(&ps4_guard_cond, &ps4_guard_mutex);
  }
}

void __cxa_guard_release(uint64_t* guard_object)
{
  unsigned char* g = (unsigned char*)guard_object;
  pthread_mutex_lock(&ps4_guard_mutex);
  g[1] = 0;
  __atomic_store_n(&g[0], 1, __ATOMIC_RELEASE);
  pthread_cond_broadcast(&ps4_guard_cond);
  pthread_mutex_unlock(&ps4_guard_mutex);
}

void __cxa_guard_abort(uint64_t* guard_object)
{
  unsigned char* g = (unsigned char*)guard_object;
  pthread_mutex_lock(&ps4_guard_mutex);
  g[1] = 0;
  pthread_cond_broadcast(&ps4_guard_cond);
  pthread_mutex_unlock(&ps4_guard_mutex);
}
