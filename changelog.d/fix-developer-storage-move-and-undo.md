## en

### Fixed
- **Developer:** Moving a tool again after an undo never uses an older copy left on the drive, so deleting the old copy can no longer remove newer files.
- **Developer:** Undo with copy back reports an error when the drive’s copy is missing, instead of reporting success with nothing copied back.
- **Developer:** A `~/.zshenv` whose MacPocket block lost its begin or end line is left untouched and reported, instead of losing the lines in between on the next change.
- **Developer:** Deleting an old copy that is stopped partway is no longer recorded as done.

## tr

### Fixed
- **Geliştirici:** Geri almadan sonra yeniden taşıma diskte kalan eski kopyayı hiç kullanmaz; eski kopyayı silmek yeni dosyaları artık silemez.
- **Geliştirici:** Geri kopyalayarak geri alma, diskteki kopya yoksa hiçbir şey geri kopyalanmadan başarılı demek yerine hata bildirir.
- **Geliştirici:** MacPocket bloğunun başlangıç ya da bitiş satırı silinmiş `~/.zshenv` dosyasına dokunulmaz ve bildirilir; aradaki satırlar artık kaybolmaz.
- **Geliştirici:** Yarıda durdurulan eski kopya silme artık tamamlanmış sayılmaz.
