# RAR fixtures

RAR archives can only be created with WinRAR's own tool, so these come from other projects' test suites, renamed.

- `rar5-parts.part01.rar`, `rar5-parts.part02.rar`: `testdata/test.part0*.rar` of
  [mholt/archives](https://github.com/mholt/archives) v0.1.2, MIT License, © 2016 Matthew Holt
  ([LICENSE-archives.txt](LICENSE-archives.txt)).
- All others: `libarchive/test/test_read_format_rar*.rar.uu` and
  `test_rar_multivolume_single_file.part*.rar.uu` of [libarchive](https://github.com/libarchive/libarchive) v3.7.4,
  decoded; New BSD License ([LICENSE-libarchive.txt](LICENSE-libarchive.txt), its `COPYING`).

Archives with unsafe paths, Turkish names and flags no fixture has are written by `RAR5Writer` in the tests.
