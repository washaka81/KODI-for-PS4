/*
 * PS4 add-on CRT (C).
 *
 * Linked into every SELF/PRX add-on built with the Kodi PS4 recipe.  It
 * has two jobs:
 *
 *  1. Run the ELF .init_array.  sceKernelLoadStartModule() calls _init,
 *     not DT_INIT_ARRAY; without this the add-on's C++ static objects
 *     (including every `static const std::string`) stay zero-initialised.
 *
 *  2. Route the C allocator symbols and the C++ operator new/delete
 *     (ps4-addon-newdelete.cpp) through the table that Kodi passes in
 *     module_start().  A SELF cannot import the main executable's
 *     malloc/free, so otherwise the add-on has a private heap and Kodi
 *     corrupts its own heap when it frees an add-on-created std::string,
 *     std::vector, PVR channel/provider, or C allocation.
 *
 * Both sides must agree on PS4AddonAllocator.h.  If the host does not
 * pass a compatible table (or an older Kodi loads the module), the CRT
 * falls back to the add-on's static libc (via the shim bootstrap arena),
 * preserving the previous behaviour.
 *
 * musl stdio state is valid only after __init_libc (the PRX loader never
 * runs the musl crt1): without it the first puts/printf from an add-on
 * or core dies (GAME-02a).  __init_libc walks envp (NULL-terminated)
 * and then the auxv pairs immediately after it in memory, and uses
 * AT_PHDR/AT_PHNUM to set up TLS for this DSO, so the auxv built here
 * carries the real program headers of this image.
 */

#include "PS4AddonAllocator.h"

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>

extern void __cxa_finalize(void*) __attribute__((weak));
extern void __init_libc(char** envp, char** argv) __attribute__((weak));
extern void* __dso_handle;
extern int posix_memalign(void**, size_t, size_t);

/* Optional C-allocator shim (libps4addonshim.a).  Older add-ons built
 * without the shim do not reference this symbol.  The bootstrap probe
 * keeps pre-module_start allocations away from the host free(). */
extern int ps4_shim_set_allocator(const void*) __attribute__((weak));
extern _Bool ps4_shim_is_bootstrap(const void*) __attribute__((weak));

#if defined(PS4_ADDON_HOSTALLOC_WRAP)
extern void* __real_malloc(size_t);
extern void __real_free(void*);
extern void* __real_calloc(size_t, size_t);
extern void* __real_realloc(void*, size_t);
extern int __real_posix_memalign(void**, size_t, size_t);
#endif

typedef void (*init_fn)(void);

extern init_fn __init_array_start[];
extern init_fn __init_array_end[];
extern init_fn __fini_array_start[];
extern init_fn __fini_array_end[];

static struct ps4_addon_allocator g_allocator;
static int g_hasAllocator;

static void run_init_array(void)
{
  for (init_fn* fn = __init_array_start; fn < __init_array_end; ++fn)
  {
    if (*fn != NULL)
      (*fn)();
  }
}

static void run_fini_array(void)
{
  for (init_fn* fn = __fini_array_end; fn > __fini_array_start; --fn)
  {
    if (*(fn - 1) != NULL)
      (*(fn - 1))();
  }
}

/* --- host allocator entry points used by ps4-addon-newdelete.cpp --- */

void* ps4crt_host_malloc(size_t size)
{
  if (g_hasAllocator)
    return g_allocator.malloc(size != 0 ? size : 1);
  return malloc(size != 0 ? size : 1);
}

void ps4crt_host_free(void* ptr)
{
  if (ptr == NULL)
    return;
  if (ps4_shim_is_bootstrap != NULL && ps4_shim_is_bootstrap(ptr))
    return;
  if (g_hasAllocator)
    g_allocator.free(ptr);
  else
    free(ptr);
}

void* ps4crt_host_aligned_malloc(size_t size, size_t alignment)
{
  void* ptr = NULL;
  if (g_hasAllocator)
  {
    if (g_allocator.posix_memalign(&ptr, alignment, size != 0 ? size : 1) != 0)
      return NULL;
    return ptr;
  }
  if (posix_memalign(&ptr, alignment, size != 0 ? size : 1) != 0)
    return NULL;
  return ptr;
}

#if defined(PS4_ADDON_HOSTALLOC_WRAP)
/* Experimental C-allocator path (see ps4-addon-newdelete.cpp). */
void* __wrap_malloc(size_t size)
{
  return ps4crt_host_malloc(size);
}

void __wrap_free(void* ptr)
{
  ps4crt_host_free(ptr);
}

void* __wrap_calloc(size_t count, size_t size)
{
  if (g_hasAllocator && g_allocator.calloc != NULL)
    return g_allocator.calloc(count, size);
  return __real_calloc(count, size);
}

void* __wrap_realloc(void* ptr, size_t size)
{
  if (ptr == NULL)
    return ps4crt_host_malloc(size);
  if (size == 0)
  {
    ps4crt_host_free(ptr);
    return NULL;
  }
  if (g_hasAllocator && g_allocator.realloc != NULL)
    return g_allocator.realloc(ptr, size);
  return __real_realloc(ptr, size);
}

int __wrap_posix_memalign(void** memptr, size_t alignment, size_t size)
{
  if (g_hasAllocator && g_allocator.posix_memalign != NULL)
    return g_allocator.posix_memalign(memptr, alignment, size);
  return __real_posix_memalign(memptr, alignment, size);
}
#endif

/* --- musl argument setup for __init_libc (GAME-02a) --- */

struct ps4crt_ehdr
{
  unsigned char ident[16];
  uint16_t type;
  uint16_t machine;
  uint32_t version;
  uint64_t entry;
  uint64_t phoff;
  uint64_t shoff;
  uint32_t flags;
  uint16_t ehsize;
  uint16_t phentsize;
  uint16_t phnum;
  uint16_t shentsize;
  uint16_t shnum;
  uint16_t shstrndx;
};

struct ps4crt_env_auxv
{
  char* env[1];
  unsigned long auxv[26];
};

static unsigned char g_ps4crt_random[16] = {0x50, 0x53, 0x34, 0x43, 0x52, 0x54,
                                            0x31, 0x32, 0x33, 0x34, 0x35, 0x36,
                                            0x37, 0x38, 0x39, 0x3a};
static char g_ps4crt_progname[] = "eboot.bin";
static char* g_ps4crt_argv[] = {g_ps4crt_progname, NULL};
static struct ps4crt_env_auxv g_ps4crt_env_auxv;

/* Locate this image's ELF header by scanning down from this function's
 * own page (16K steps, the PRX segment alignment) for the ELF magic.
 * Every probed page is inside the first LOAD segment (module_start is
 * linked near its start), and the scan stops at the first valid header;
 * if none matches within 256K, give up (skip __init_libc) rather than
 * guess. */
static const struct ps4crt_ehdr* ps4crt_find_ehdr(void)
{
  extern int module_start(size_t, const void*);
  const uintptr_t fn = (uintptr_t)(void*)module_start;
  uintptr_t cand = fn & ~(uintptr_t)0x3fff;
  for (;;)
  {
    const unsigned char* base = (const unsigned char*)cand;
    if (base[0] == 0x7f && base[1] == 'E' && base[2] == 'L' && base[3] == 'F')
    {
      const struct ps4crt_ehdr* ehdr = (const struct ps4crt_ehdr*)base;
      if (ehdr->machine == 62 && ehdr->phoff != 0 && ehdr->phoff < 0x10000 &&
          ehdr->phentsize == 56 && ehdr->phnum != 0)
        return ehdr;
    }
    if (fn - cand >= 0x40000)
      break;
    cand -= 0x4000;
  }
  return NULL;
}

static void ps4crt_init_libc(void)
{
  if (__init_libc == NULL)
    return;
  const struct ps4crt_ehdr* ehdr = ps4crt_find_ehdr();
  if (ehdr == NULL)
    return; /* leave musl stdio uninitialised rather than fault */

  const uintptr_t base = (uintptr_t)ehdr;
  unsigned long* auxv = g_ps4crt_env_auxv.auxv;
  unsigned n = 0;
  auxv[n++] = 3;  /* AT_PHDR */
  auxv[n++] = (unsigned long)(base + ehdr->phoff);
  auxv[n++] = 4;  /* AT_PHENT */
  auxv[n++] = ehdr->phentsize;
  auxv[n++] = 5;  /* AT_PHNUM */
  auxv[n++] = ehdr->phnum;
  auxv[n++] = 6;  /* AT_PAGESZ */
  auxv[n++] = 16384;
  auxv[n++] = 8;  /* AT_FLAGS */
  auxv[n++] = 0;
  auxv[n++] = 9;  /* AT_ENTRY */
  auxv[n++] = (unsigned long)(base + ehdr->entry);
  auxv[n++] = 11; /* AT_UID */
  auxv[n++] = 0;
  auxv[n++] = 12; /* AT_EUID */
  auxv[n++] = 0;
  auxv[n++] = 13; /* AT_GID */
  auxv[n++] = 0;
  auxv[n++] = 14; /* AT_EGID */
  auxv[n++] = 0;
  auxv[n++] = 16; /* AT_HWCAP */
  auxv[n++] = 0;
  auxv[n++] = 23; /* AT_SECURE */
  auxv[n++] = 0;
  auxv[n++] = 25; /* AT_RANDOM */
  auxv[n++] = (unsigned long)(uintptr_t)g_ps4crt_random;
  auxv[n++] = 31; /* AT_EXECFN */
  auxv[n++] = (unsigned long)(uintptr_t)g_ps4crt_progname;
  auxv[n++] = 0;
  auxv[n++] = 0;

  g_ps4crt_env_auxv.env[0] = NULL;
  __init_libc(g_ps4crt_env_auxv.env, g_ps4crt_argv);
}

int module_start(size_t args, const void* argp)
{
  if (argp != NULL && args >= PS4_ADDON_ALLOCATOR_MIN_SIZE)
  {
    const struct ps4_addon_allocator* table = (const struct ps4_addon_allocator*)argp;
    if (table->version == PS4_ADDON_ALLOCATOR_VERSION &&
        table->size >= PS4_ADDON_ALLOCATOR_MIN_SIZE && table->malloc != NULL &&
        table->free != NULL)
    {
      /* Copy only what the host provided: an older 48-byte host table must
       * not be over-read into the optional fields of a newer struct. */
      memset(&g_allocator, 0, sizeof(g_allocator));
      const size_t copyBytes =
          table->size < sizeof(g_allocator) ? table->size : sizeof(g_allocator);
      memcpy(&g_allocator, table, copyBytes);
      g_hasAllocator = 1;
      if (ps4_shim_set_allocator != NULL)
        ps4_shim_set_allocator(table);
    }
  }

  /* musl stdio/locking state is only valid after __init_libc (the PRX
   * loader never runs the musl crt1): without it the first puts/printf
   * from an add-on or core dies (GAME-02a).  The allocator table is
   * already installed for any malloc it does. */
  ps4crt_init_libc();

  /*
   * The constructor list runs after the allocator is installed: several
   * add-ons construct namespace-scope std::string objects here.
   */
  run_init_array();
  return 0;
}

int module_stop(size_t args, const void* argp)
{
  (void)args;
  (void)argp;

  run_fini_array();

  /*
   * C++ destructors registered through __cxa_atexit belong to this module.
   * Run them while the code is still mapped.
   */
  if (__cxa_finalize != NULL)
    __cxa_finalize(&__dso_handle);

  return 0;
}

/* --- stdio output interposition (GAME-02a) ---
 *
 * The first puts/printf from a core dies inside this DSO's musl stdio
 * (FILE locking/overflow) even after __init_libc, while raw
 * open/write syscalls from the same DSO work.  These strong symbols
 * are pulled in ahead of libc-hostalloc's stdio output functions and
 * emit through a plain file descriptor instead: core debug output
 * lands in /data/kodi-ps4/prx-stdio.log.  File-stream functions
 * (fopen/fread/fwrite...) are untouched and keep using musl FILEs. */
static int g_ps4crt_stdio_fd = -2;

static int ps4crt_stdio_fd(void)
{
  if (g_ps4crt_stdio_fd == -2)
  {
    const int fd = open("/data/kodi-ps4/prx-stdio.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    g_ps4crt_stdio_fd = fd >= 0 ? fd : 2;
  }
  return g_ps4crt_stdio_fd;
}

static int ps4crt_write_all(const char* buf, size_t len)
{
  const int fd = ps4crt_stdio_fd();
  size_t off = 0;
  while (off < len)
  {
    const ssize_t written = write(fd, buf + off, len - off);
    if (written <= 0)
      return -1;
    off += (size_t)written;
  }
  return 0;
}

int puts(const char* s)
{
  if (s == NULL)
    return -1;
  if (ps4crt_write_all(s, strlen(s)) < 0)
    return -1;
  if (ps4crt_write_all("\n", 1) < 0)
    return -1;
  return 0;
}

int fputs(const char* s, FILE* stream)
{
  (void)stream;
  if (s == NULL)
    return -1;
  return ps4crt_write_all(s, strlen(s));
}

int putchar(int c)
{
  const char ch = (char)c;
  return ps4crt_write_all(&ch, 1) < 0 ? -1 : c;
}

int printf(const char* fmt, ...)
{
  char buf[1024];
  va_list ap;
  va_start(ap, fmt);
  const int n = vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if (n < 0)
    return n;
  const size_t len = (size_t)n < sizeof(buf) ? (size_t)n : sizeof(buf) - 1;
  (void)ps4crt_write_all(buf, len);
  return n;
}

/* musl's ioctl object calls the internal _ioctl by name.  When no other
 * object in the add-on pulls in the TU that defines it, the PRX is left
 * with an unresolved _ioctl import and sceKernelLoadStartModule rejects
 * the module (0x8002000d, seen with a binary add-on).  Forward it to the
 * public ioctl, which resolves to libkernel because libc-hostalloc.a
 * drops ioctl.lo (see build-ps4-addon-shim.sh): keeping the libc ioctl
 * here would recurse _ioctl -> ioctl -> _ioctl until the stack dies. */
int _ioctl(int fd, unsigned long request, ...)
{
  va_list ap;
  va_start(ap, request);
  void* arg = va_arg(ap, void*);
  va_end(ap);
  return ioctl(fd, request, arg);
}

/* --- fopen split diagnostic --------------------------------------------
 *
 * The write-mode fopen crashes inside musl stdio on Orbis while read-mode
 * opens work.  With the /data/kodi-ps4/prx-stdio-diag marker the call is
 * split into open() + fdopen() with a marker after each, so the crash is
 * pinned to one of them.  Without the marker it calls the real fopen.
 */
extern FILE* __real_fopen(const char* path, const char* mode);

static int ps4crt_diag_enabled(void)
{
  static int enabled = -1;
  if (enabled < 0)
    enabled = access("/data/kodi-ps4/prx-stdio-diag", F_OK) == 0;
  return enabled;
}

static void ps4crt_diag(const char* what, long value)
{
  char line[96];
  const int length = snprintf(line, sizeof(line), "diag %s %ld\n", what, value);
  if (length > 0)
    (void)ps4crt_write_all(line, (size_t)length);
}

static int ps4crt_mode_flags(const char* mode)
{
  const int plus = strchr(mode, '+') != NULL;
  switch (mode[0])
  {
    case 'r': return plus ? O_RDWR : O_RDONLY;
    case 'w': return (plus ? O_RDWR : O_WRONLY) | O_CREAT | O_TRUNC;
    case 'a': return (plus ? O_RDWR : O_WRONLY) | O_CREAT | O_APPEND;
    default: errno = EINVAL; return -1;
  }
}

FILE* __wrap_fopen(const char* path, const char* mode)
{
  if (path == NULL || mode == NULL || !ps4crt_diag_enabled())
    return __real_fopen(path, mode);
  const int flags = ps4crt_mode_flags(mode);
  ps4crt_diag("fopen-mode", flags);
  const int fd = flags < 0 ? -1 : open(path, flags, 0666);
  ps4crt_diag("fopen-open", fd);
  if (fd < 0)
    return NULL;
  FILE* const file = fdopen(fd, mode);
  ps4crt_diag("fopen-fdopen", (long)(intptr_t)file);
  if (file == NULL)
    close(fd);
  return file;
}

/* --- fstat/stat size correction (Orbis) ---------------------------------
 *
 * The Orbis kernel reports stale st_size values from fstat()/stat(): a
 * fresh descriptor can see a previous on-disk state. Kodi's own VFS
 * works around it with lseek; binary add-ons link their own libc, so the
 * CRT corrects the size here for every add-on linked with
 * --wrap=fstat/--wrap=stat (link-ps4-addon.sh). lseek is trustworthy.
 */
extern int __real_fstat(int fd, struct stat* st);
extern int __real_stat(const char* path, struct stat* st);

static void ps4crt_fix_size_fd(int fd, struct stat* st)
{
  if (st == NULL || !S_ISREG(st->st_mode))
    return;
  const off_t current = lseek(fd, 0, SEEK_CUR);
  if (current < 0)
    return;
  const off_t end = lseek(fd, 0, SEEK_END);
  (void)lseek(fd, current, SEEK_SET);
  if (end >= 0)
    st->st_size = end;
}

int __wrap_fstat(int fd, struct stat* st)
{
  const int rc = __real_fstat(fd, st);
  if (rc == 0)
    ps4crt_fix_size_fd(fd, st);
  return rc;
}

int __wrap_stat(const char* path, struct stat* st)
{
  const int rc = __real_stat(path, st);
  if (rc == 0 && path != NULL && st != NULL && S_ISREG(st->st_mode))
  {
    const int fd = open(path, O_RDONLY);
    if (fd >= 0)
    {
      const off_t end = lseek(fd, 0, SEEK_END);
      close(fd);
      if (end >= 0)
        st->st_size = end;
    }
  }
  return rc;
}

/* ------------------------------------------------------------------------- */
/* dlopen family: forward to the host module loader when the table carries */
/* it (size >= 88).  Add-ons that dlopen their own payloads work unpatched; */
/* without the fields this stays ENOSYS/null.                               */
/* ------------------------------------------------------------------------- */

void* dlopen(const char* path, int flags)
{
  if (g_hasAllocator && g_allocator.dlopen != NULL)
    return g_allocator.dlopen(path, flags);
  errno = ENOSYS;
  return NULL;
}

void* dlsym(void* handle, const char* symbol)
{
  if (g_hasAllocator && g_allocator.dlsym != NULL)
    return g_allocator.dlsym(handle, symbol);
  errno = ENOSYS;
  return NULL;
}

int dlclose(void* handle)
{
  if (g_hasAllocator && g_allocator.dlclose != NULL)
    return g_allocator.dlclose(handle);
  errno = ENOSYS;
  return -1;
}

char* dlerror(void)
{
  if (g_hasAllocator && g_allocator.dlerror != NULL)
    return g_allocator.dlerror();
  return "dlopen: host module loader unavailable";
}
