/*
 *  Copyright (C) 2026 Team Kodi
 *  This file is part of Kodi - https://kodi.tv
 *
 *  SPDX-License-Identifier: GPL-2.0-or-later
 *  See LICENSES/README.md for more information.
 */

#pragma once

/* ABI between the PS4 host and the add-on CRT.
 *
 * A PS4 SELF cannot import malloc/free from the main executable: the SELF
 * loader resolves imports against system libraries only, and Kodi's static
 * libc is not one of them.  Add-ons linked against their own static libc
 * therefore have a private heap.  When Kodi frees a std::string or a
 * std::vector allocated by the add-on, it calls its own free() on a pointer
 * from that private heap, corrupting the process.
 *
 * PS4ModuleLoad() passes this table to sceKernelLoadStartModule(); the
 * add-on CRT copies it before running .init_array.  The validated recipe
 * routes operator new/delete through it; the optional C allocator wrappers
 * (PS4_ADDON_HOSTALLOC_WRAP) are still experimental.
 *
 * The struct is defined once in C terms so the CRT is plain C; C++ callers
 * use the PS4Addon namespace aliases below.  It must stay layout-compatible
 * with struct ps4shim_allocator in tools/ps4-addon-shim/ps4_shim.h
 * (asserted by scripts/test-ps4-addon-shim.cpp). */

#include <stddef.h>
#include <stdint.h>

#define PS4_ADDON_ALLOCATOR_VERSION 1u

/* v1 tables are 48 bytes; optional fields are present only when size
 * covers them: malloc_usable_size at size >= 56, the dlopen family at
 * size >= 88.  Version stays 1 so older add-on CRTs keep accepting the
 * table; receivers copy min(reported size, sizeof(table)) bytes. */
#define PS4_ADDON_ALLOCATOR_MIN_SIZE 48u
#define PS4_ADDON_ALLOCATOR_USABLE_SIZE_OFFSET 48u
#define PS4_ADDON_ALLOCATOR_DLOPEN_OFFSET 56u

#ifdef __cplusplus
extern "C" {
#endif

struct ps4_addon_allocator
{
  uint32_t version;
  uint32_t size;
  void* (*malloc)(size_t);
  void (*free)(void*);
  void* (*calloc)(size_t, size_t);
  void* (*realloc)(void*, size_t);
  int (*posix_memalign)(void**, size_t, size_t);
  /* Optional (size >= 56): host malloc_usable_size, or null. */
  uint64_t (*malloc_usable_size)(void*);
  /* Optional (size >= 88): host module loader (PS4ModuleHost), or null.
   * The add-on CRT's dlopen/dlsym/dlclose/dlerror forward here so binary
   * add-ons that load their own payloads work unpatched. */
  void* (*dlopen)(const char*, int);
  void* (*dlsym)(void*, const char*);
  int (*dlclose)(void*);
  char* (*dlerror)(void);
};

#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
#include <cstddef>
#include <cstdint>

namespace PS4Addon
{
constexpr std::uint32_t ALLOCATOR_VERSION = PS4_ADDON_ALLOCATOR_VERSION;
constexpr std::uint32_t ALLOCATOR_MIN_SIZE = PS4_ADDON_ALLOCATOR_MIN_SIZE;
constexpr std::uint32_t ALLOCATOR_USABLE_SIZE_OFFSET = PS4_ADDON_ALLOCATOR_USABLE_SIZE_OFFSET;
constexpr std::uint32_t ALLOCATOR_DLOPEN_OFFSET = PS4_ADDON_ALLOCATOR_DLOPEN_OFFSET;

using Allocator = ps4_addon_allocator;

static_assert(sizeof(void*) == 8, "PS4 add-on allocator requires 64-bit pointers");
static_assert(sizeof(Allocator) == 88, "allocator table size changed");
static_assert(offsetof(Allocator, malloc) == 8, "allocator.malloc offset");
static_assert(offsetof(Allocator, posix_memalign) == 40, "allocator.posix_memalign offset");
static_assert(offsetof(Allocator, malloc_usable_size) == ALLOCATOR_USABLE_SIZE_OFFSET,
              "allocator.malloc_usable_size offset");
static_assert(offsetof(Allocator, dlopen) == ALLOCATOR_DLOPEN_OFFSET, "allocator.dlopen offset");
} // namespace PS4Addon
#endif
