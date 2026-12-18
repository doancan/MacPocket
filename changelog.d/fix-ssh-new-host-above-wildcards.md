## en

### Fixed
- SSH Manager adds a new host above any wildcard block that also matches it, such as Host * !bastion or Host *.internal, so its settings take effect.
- SSH Manager warns when an earlier wildcard block or the top of the file overrides a host’s setting, because ssh uses the first value it finds.

## tr

### Fixed
- SSH Yöneticisi yeni bir hostu, ona da uyan Host * !bastion veya Host *.internal gibi joker blokların üstüne ekler; böylece ayarları geçerli olur.
- SSH Yöneticisi, daha önce gelen bir joker blok ya da dosyanın başı bir hostun ayarını geçersiz kıldığında uyarır; ssh ilk bulduğu değeri kullanır.
