# `libps4addonshim`

Shim for Kodi binary add-ons on PS4/Orbis.

- `ps4_shim.h` — allocator ABI (v1, 48 bytes) and 64-bit `static_assert`.
- `ps4_shim_alloc.c` — strong `malloc/free/calloc/realloc/
  posix_memalign`; bootstrap arena until `module_start`.
- `ps4_shim_bits.S` — 64-bit load/store probes.
- `crtprx.c` — PRX entry from GoldHEN_Plugins_SDK (MIT).

Build:

```sh
./scripts/build-ps4-addon-shim.sh
```

Link an add-on:

```sh
./scripts/link-ps4-addon.sh --archive example-addon.a --out out/example-addon
```

The link replaces the toolchain libc allocator objects with this shim
(`libc-hostalloc.a`) so the add-on and Kodi share one heap. Keep the shim
and the allocator bridge in every binary add-on build. See
`port/README.md` and `docs/ADDONS-SUPPORT.md`.
