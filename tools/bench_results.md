# bench results (H0 harness)

Appendix to docs/bench-harness.md: one dated entry per green run. Numbers never stand alone; each entry pins toolchain, flags, date, and machine.

## 2026-12-08 17:43:52 (unix 1796739232)

- toolchain: `V 0.5.3 26d024d`; flags: `-cc gcc -path vlib|@vlib`; machine: DEVMASTER / Windows_NT AMD64
- A array-sum: median 3000000 ns (3.000 ms); runs (ns): [3000000, 3000000, 3000000, 3000000, 3000000]
- B cons-walk: median 29000000 ns (29.000 ms); runs (ns): [33000000, 29000000, 28000000, 36000000, 28000000]
- B/A: 9.667x (A faster). Each run best-of-3 in-process; medians over 5 alternating A/B process runs.
- guards: reader_probe over 8 examples/*.blip byte-identical (10635 bytes); checksums agree on all runs (44999850000).

## 2026-12-12 13:48:34 (unix 1797070714)

- toolchain: `V 0.5.3 26d024d`; flags: `-cc gcc -path vlib|@vlib`; machine: DEVMASTER / Windows_NT AMD64
- A array-sum: median 3000000 ns (3.000 ms); runs (ns): [3000000, 3000000, 3000000, 3000000, 3000000]
- B cons-walk: median 28000000 ns (28.000 ms); runs (ns): [28000000, 27000000, 29000000, 28000000, 26000000]
- B/A: 9.333x (A faster). Each run best-of-3 in-process; medians over 5 alternating A/B process runs.
- guards: reader_probe over 8 examples/*.blip byte-identical (10635 bytes); checksums agree on all runs (44999850000).

## 2026-12-12 14:03:22 (unix 1797071602)

- toolchain: `V 0.5.3 26d024d`; flags: `-cc gcc -path vlib|@vlib`; machine: DEVMASTER / Windows_NT AMD64
- A array-sum: median 3000000 ns (3.000 ms); runs (ns): [3000000, 3000000, 3000000, 3000000, 3000000]
- B cons-walk: median 31000000 ns (31.000 ms); runs (ns): [31000000, 36000000, 30000000, 33000000, 28000000]
- B/A: 10.333x (A faster). Each run best-of-3 in-process; medians over 5 alternating A/B process runs.
- guards: reader_probe over 8 examples/*.blip byte-identical (10635 bytes); checksums agree on all runs (44999850000).

## 2026-12-12 14:59:10 (unix 1797074950)

- toolchain: `V 0.5.3 26d024d`; flags: `-cc gcc -path vlib|@vlib`; machine: DEVMASTER / Windows_NT AMD64
- A array-sum: median 3000000 ns (3.000 ms); runs (ns): [4000000, 3000000, 3000000, 5000000, 3000000]
- B cons-walk: median 30000000 ns (30.000 ms); runs (ns): [29000000, 30000000, 29000000, 31000000, 34000000]
- B/A: 10.000x (A faster). Each run best-of-3 in-process; medians over 5 alternating A/B/C process runs.
- C machine-sum (REAL CEK via run_str tail-recursive sum): median 60000000 ns (60.000 ms); runs (ns): [63000000, 60000000, 59000000, 57000000, 67000000]
- C/A: 20.000x (A faster). C checksum verified independently as n*(n-1)/2 = 12497500 for n=5000 (agrees on all 5 C runs).
- guards: reader_probe over 8 examples/*.blip byte-identical (10635 bytes); checksums agree on all runs (44999850000).

## 2026-12-12 15:00:21 (unix 1797075021)

- toolchain: `V 0.5.3 26d024d`; flags: `-cc gcc -path vlib|@vlib`; machine: DEVMASTER / Windows_NT AMD64
- A array-sum: median 3000000 ns (3.000 ms); runs (ns): [3000000, 4000000, 3000000, 3000000, 3000000]
- B cons-walk: median 30000000 ns (30.000 ms); runs (ns): [28000000, 36000000, 30000000, 30000000, 34000000]
- B/A: 10.000x (A faster). Each run best-of-3 in-process; medians over 5 alternating A/B/C process runs.
- C machine-sum (REAL CEK via run_str tail-recursive sum): median 63000000 ns (63.000 ms); runs (ns): [63000000, 75000000, 60000000, 63000000, 63000000]
- C/A: 21.000x (A faster). C checksum verified independently as n*(n-1)/2 = 12497500 for n=5000 (agrees on all 5 C runs).
- guards: reader_probe over 8 examples/*.blip byte-identical (10635 bytes); checksums agree on all runs (44999850000).

