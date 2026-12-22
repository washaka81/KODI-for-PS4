/* Host test for the C owner-limits core (PS4OwnerLimits.c). */
#include "PS4OwnerLimits.h"

#include <stdio.h>
#include <string.h>

static int failures;

static void check(const char* what, uint64_t got, uint64_t want)
{
  if (got != want)
  {
    fprintf(stderr, "FAIL: %s got=%llu want=%llu\n", what, (unsigned long long)got,
            (unsigned long long)want);
    ++failures;
  }
}

static void set_entry(struct ps4owner_limit_entry* e, const char* key, uint64_t mb)
{
  snprintf(e->key, sizeof(e->key), "%s", key);
  e->megabytes = mb;
}

int main(void)
{
  const uint64_t mib = 1024ULL * 1024ULL;
  uint64_t soft = 0, hard = 0;
  struct ps4owner_limit_entry entries[8] = {};
  int n = 0;

  /* Code defaults by prefix. */
  ps4owner_resolve_limits("pvr.iptvsimple", entries, 0, &soft, &hard);
  check("pvr soft", soft, 96 * mib);
  check("pvr hard", hard, 160 * mib);
  ps4owner_resolve_limits("game.libretro.nx", entries, 0, &soft, &hard);
  check("game soft", soft, 96 * mib);
  check("game hard", hard, 192 * mib);
  ps4owner_resolve_limits("script.foo", entries, 0, &soft, &hard);
  check("default soft", soft, 64 * mib);
  check("default hard", hard, 128 * mib);

  /* Precedence: exact > prefix > default_*. */
  set_entry(&entries[n++], "default_soft_mb", 10);
  set_entry(&entries[n++], "default_hard_mb", 20);
  set_entry(&entries[n++], "pvr.soft_mb", 30);
  set_entry(&entries[n++], "pvr.iptvsimple.hard_mb", 40);
  ps4owner_resolve_limits("pvr.iptvsimple", entries, n, &soft, &hard);
  check("prefix soft wins over default", soft, 30 * mib);
  check("exact hard wins over code default", hard, 40 * mib);
  ps4owner_resolve_limits("script.foo", entries, n, &soft, &hard);
  check("default_* soft", soft, 10 * mib);
  check("default_* hard", hard, 20 * mib);

  /* Clamps: soft <= 2048, hard <= 4096, hard >= soft unless hard == 0. */
  n = 0;
  set_entry(&entries[n++], "default_soft_mb", 99999);
  set_entry(&entries[n++], "default_hard_mb", 99999);
  ps4owner_resolve_limits("script.foo", entries, n, &soft, &hard);
  check("soft clamp", soft, 2048 * mib);
  check("hard clamp", hard, 4096 * mib);

  n = 0;
  set_entry(&entries[n++], "default_soft_mb", 100);
  set_entry(&entries[n++], "default_hard_mb", 50);
  ps4owner_resolve_limits("script.foo", entries, n, &soft, &hard);
  check("hard lifted to soft", hard, 100 * mib);

  n = 0;
  set_entry(&entries[n++], "default_hard_mb", 0);
  ps4owner_resolve_limits("script.foo", entries, n, &soft, &hard);
  check("hard zero stays unlimited", hard, 0);

  /* Parse + load round trip via a temp file. */
  const char* path = "/tmp/ps4-owner-limits-test.conf";
  FILE* f = fopen(path, "w");
  if (f == NULL)
  {
    fprintf(stderr, "FAIL: cannot write temp conf\n");
    return 1;
  }
  fputs("# comment\ndefault_soft_mb = 11 ; inline\n\nbadline\nneg.soft_mb=-5\n"
        "game.hard_mb = 222\ntrailing_junk = 12x\n",
        f);
  fclose(f);

  struct ps4owner_limit_entry parsed[PS4OWNER_MAX_ENTRIES];
  const int count = ps4owner_parse_limit_file(path, parsed, PS4OWNER_MAX_ENTRIES);
  check("parsed count", (uint64_t)count, 2);
  ps4owner_load_limits(path, "game.libretro.nx", &soft, &hard);
  check("parsed soft from default_*", soft, 11 * mib);
  check("parsed hard from prefix", hard, 222 * mib);
  check("missing file still resolves defaults via load",
        ({ uint64_t s2, h2; ps4owner_load_limits("/tmp/ps4-owner-limits-missing.conf", "script.foo",
                                                 &s2, &h2);
           s2; }),
        64 * mib);

  if (failures != 0)
  {
    fprintf(stderr, "owner-limits FAIL (%d)\n", failures);
    return 1;
  }
  printf("owner-limits PASS\n");
  return 0;
}
