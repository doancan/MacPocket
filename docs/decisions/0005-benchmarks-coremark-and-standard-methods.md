# 0005. Benchmarks: vendored CoreMark and standard methods

Status: Accepted

## Context

The Benchmark page needs CPU, GPU, memory and disk scores that people can compare with
numbers they already know. The best-known suites (Geekbench, Cinebench, 3DMark) are
proprietary: their scores cannot be reproduced or labelled as theirs. A score is only
useful if its method is public and the result is checked, and a Debug build must
measure the same code as a Release build.

## Decision

- **CPU:** vendor EEMBC CoreMark unmodified as the C target `CCoreMark`. It is
  Apache-2.0 licensed with a trademark agreement that allows the CoreMark® name for
  results from unmodified sources run by its rules. Only the porting files
  (`core_portme.*` plus a small entry point) are ours. The upstream revision and file
  list are recorded in `Sources/CCoreMark/UPSTREAM.json`. CoreMark runs in-process
  with `MULTITHREAD` compiled at its maximum and the context count set at run time,
  as its porting notes suggest.
- **Memory, disk, GPU:** independent implementations of public methods in standard
  units — STREAM (McCalpin) for bandwidth, CrystalDiskMark's profiles for disk
  (`F_NOCACHE`, `F_FULLFSYNC`, incompressible data), FMA throughput, copy bandwidth
  and MPS SGEMM for the GPU. No third-party code is copied.
- **Own module:** everything lives in `MacPocketBenchmark`, used by the app and the probe only, so the
  privileged helper (which links `MacPocketCore`) carries no benchmark code or Metal dependency.
- **Hot loops in C:** `CCoreMark` and `CBenchKernels` are compiled with `-O3` in every
  configuration, so Debug and Release builds measure the same machine code.
- **MacPocket Score:** each test is scored against one reference Mac (= 1000);
  groups are geometric means. The overall score covers CPU, GPU and memory; disk is
  scored separately because it depends on the chosen volume. Scores carry
  `BenchmarkSuite.version` and are compared only within one version.
- **Validation:** every workload checks its output (CoreMark CRCs, STREAM replay, CPU
  references for GPU kernels, LZFSE round-trip, SHA-256 equality) before a number is
  accepted.

## Consequences

- CoreMark results line up with published CoreMark tables; the other tests line up
  with tools that use the same method and units (AmorphousDiskMark, STREAM, Apple's
  TFLOPS figures).
- A CoreMark run (≥ 10 s) cannot be interrupted; stopping takes effect when it ends.
- Changing a workload means bumping `BenchmarkSuite.version` and re-measuring the
  reference values in `BenchmarkScoring`.
- The CoreMark trademark notice ships with the app and in `THIRD_PARTY_NOTICES.md`.
