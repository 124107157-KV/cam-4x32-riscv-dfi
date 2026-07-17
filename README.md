# cam_4x32 — 4-Entry, 32-Bit Content Addressable Memory (SystemVerilog)

A small, synthesizable **Content Addressable Memory (CAM)** with 4 entries of
32 bits each, written to answer the coding-challenge prompt:

> Write a SystemVerilog module for a 4-entry, 32-bit Content Addressable
> Memory (CAM). Include a testbench verifying correct match/miss signals.

This is framed (per the challenge title) as a building block for
**tightly-coupled data-flow integrity** hardware in a RISC-V context: a CAM
like this is the kind of structure you'd use to hold a small working set of
tagged values — e.g. a shadow-stack return-address set, a capability/pointer
allow-list, or a set of addresses flagged by a taint-tracking scheme — that
must be checked against every memory access in a single cycle, tightly
coupled to the core's load/store pipeline rather than sitting off on a slow
bus.

## What is a CAM, and why not just use a register file?

A normal SRAM/register file is addressed by *location*: you supply an index
and get back the data stored there. A CAM is addressed by *content*: you
supply a data word and the hardware tells you **whether** that word is
present, and **where**, by comparing it against every stored entry in
parallel, in one cycle. That's the whole point — a CAM trades area (one
comparator per entry) for O(1) search latency, which is exactly what you
want for a small, hot lookup table on a critical path (e.g. "is this
load/store address on the protected list?") where a linear scan through a
register file would take DEPTH cycles.

## Repository layout

```
.
├── rtl/
│   └── cam_4x32.sv        # The CAM module (design under test)
├── tb/
│   └── cam_4x32_tb.sv     # Self-checking testbench
├── sim/                   # Simulation build output (created by `make`)
├── Makefile                # Build/run/lint/clean targets
├── LICENSE                  # MIT
└── README.md                 # This file
```

## Interface

| Port               | Dir | Width        | Description                                                        |
|---------------------|-----|--------------|----------------------------------------------------------------------|
| `clk`               | in  | 1            | Clock                                                                |
| `rst_n`             | in  | 1            | Active-low, **synchronous** reset. Clears all valid bits.            |
| `write_en`          | in  | 1            | Write a new entry                                                    |
| `write_addr`        | in  | `$clog2(DEPTH)` | Entry index to write (direct-addressed, like a tiny register file) |
| `write_data`        | in  | `WIDTH`      | Data to store at `write_addr`                                        |
| `invalidate_en`     | in  | 1            | Clear the valid bit of `invalidate_addr` without touching the data   |
| `invalidate_addr`   | in  | `$clog2(DEPTH)` | Entry index to invalidate                                          |
| `search_en`         | in  | 1            | Enable the content search this cycle                                 |
| `search_data`       | in  | `WIDTH`      | Value to search for                                                   |
| `match`             | out | 1            | 1 = at least one valid entry equals `search_data`                    |
| `miss`              | out | 1            | 1 = `search_en` was high and no valid entry matched                  |
| `match_addr`        | out | `$clog2(DEPTH)` | Index of the matching entry (see priority policy below)           |
| `match_onehot`      | out | `DEPTH`      | One-hot vector, one bit per entry that matched                       |

`DEPTH` (default 4) and `WIDTH` (default 32) are module parameters, so the
same RTL scales to other CAM sizes without modification — I parameterized it
rather than hardcoding "4" and "32" so the design is reusable, which is
generally expected of production-quality RTL even for a fixed-spec exercise.

### Write port — synchronous, direct-addressed

Writes behave like an ordinary 4-entry register file: on the rising clock
edge, if `write_en` is high, `write_data` is stored at `write_addr` and that
entry's valid bit is set. This keeps the write side simple and predictable
(single-cycle, no allocation policy to reason about) since the challenge
doesn't call for automatic replacement/eviction (e.g. LRU) — the caller
manages which index to use.

### Search port — combinational, fully parallel

Every valid entry is compared against `search_data` **in the same cycle**
`search_en` is asserted — this is the defining property of a CAM versus a
regular memory. The comparison is built with a `generate` loop instantiating
one equality comparator per entry, so it's structurally clear that the
compares happen in parallel, not as a sequential scan.

- `match` is high iff at least one valid entry matched.
- `miss` is high iff a search was performed (`search_en=1`) and nothing
  matched. Note `match` and `miss` are always complementary *when
  `search_en=1`*, and both low when `search_en=0` (no search requested —
  the outputs are not asserted "for free").

### Priority policy on duplicate values

Nothing prevents the same value from being written into two different
entries. If that happens and a search matches more than one entry,
`match_addr` reports the **lowest index** (entry 0 has highest priority) —
a standard fixed-priority encoder — while `match_onehot` still shows every
entry that matched, so a caller that cares about duplicates isn't forced to
lose that information.

### Invalidate port

`invalidate_en`/`invalidate_addr` clears a single entry's valid bit without
touching its stored data — the usual pattern for cache/CAM-line eviction,
where you want a fast "forget this entry" operation that's cheaper than a
full write. If `write_en` and `invalidate_en` target the **same** address in
the same cycle, the write wins (documented explicitly in the RTL comments).

### Reset

Reset is **synchronous** and active-low, and only clears the valid bits, not
the stored data — this mirrors how real CAM/TCAM and cache tag arrays are
usually reset in silicon: clearing every valid bit is cheap, clearing every
data bit is unnecessary die area/power/time to spend on data that will
simply be marked invalid.

## Testbench (`tb/cam_4x32_tb.sv`)

Self-checking, no manual waveform inspection required — every check goes
through a `check()` task that increments pass/fail counters and prints a
`[PASS]`/`[FAIL]` line, ending in a summary. Coverage:

1. **Reset** — after reset, the CAM is empty and any search misses.
2. **Basic write + hit** — write 4 distinct values, confirm each is found at
   the correct index.
3. **Miss** — searching for a value that was never written correctly misses.
4. **Overwrite** — rewriting an entry makes the *old* value stop matching and
   the *new* value start matching at that index.
5. **Duplicate values / priority** — write the same value into two entries;
   confirm the lowest index wins `match_addr` and `match_onehot` shows both.
6. **Invalidate** — an invalidated entry can no longer be matched, and the
   slot is reusable after a fresh write.
7. **`search_en` gating** — confirm `match`/`miss` are both deasserted when
   `search_en=0`, even when the search data would otherwise match — this
   catches a common bug where `miss` is computed as simply `!match` without
   also gating on `search_en`.

All 12 checks currently **pass**.

## Building & running

Requirements: [Icarus Verilog](http://iverilog.icarus.com/) (`iverilog`,
`vvp`), IEEE-1800-2012 SystemVerilog support (v11+; developed and verified
against v12.0).

```bash
make sim      # compile + run; prints PASS/FAIL for every check + a summary
make wave     # run, then open sim/cam_4x32_tb.vcd in GTKWave (if installed)
make lint     # optional lint pass with Verilator, if installed
make clean    # remove build artifacts
```

Example output:

```
[PASS] reset: search on empty CAM misses
[PASS] basic: entry 0 hits
[PASS] basic: entry 2 hits
[PASS] basic: entry 3 hits
[PASS] miss: unwritten value misses
[PASS] overwrite: old value no longer matches
[PASS] overwrite: new value matches at entry 1
[PASS] duplicate: lowest index (2) wins priority
[PASS] duplicate: onehot shows both entries 2 and 3
[PASS] invalidate: invalidated entry no longer matches
[PASS] invalidate: entry usable again after re-write
--------------------------------------------------
TEST SUMMARY: 12 passed, 0 failed
RESULT: ALL TESTS PASSED
--------------------------------------------------
```

## Design notes / things I'd revisit for a real ASIC flow

- **Synthesis note:** the comparators (`cam_data[g] == search_data`) and the
  priority encoder are the area/power cost centers of a real CAM. For
  `DEPTH=4` this is trivial; a production TCAM with hundreds of entries
  would use dedicated match-line circuit styles rather than a plain
  behavioral `==`, which is out of scope for an RTL/functional exercise like
  this one.
- **Timing:** the search path is purely combinational (no output register on
  `match`/`match_addr`), so at larger `DEPTH` this becomes the critical path.
  For a tightly-coupled DFI checker sitting in front of every load/store,
  you'd likely want to register the search result and pipeline the check by
  a cycle, trading one cycle of latency for closing timing.
- **No built-in replacement policy.** The caller chooses `write_addr`
  explicitly; if this were extended into a real cache/CAM-based
  taint-tracking table you'd add an allocator (round-robin, LRU, etc.) on
  top of this module rather than inside it, keeping the storage/compare core
  reusable.

## License

MIT — see [LICENSE](LICENSE).
