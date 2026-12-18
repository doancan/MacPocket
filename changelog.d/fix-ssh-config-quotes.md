## en

### Fixed
- SSH Manager reads single quotes and backslash escapes in the config as ssh does, so quoted aliases and paths with spaces or # show correctly.
- SSH Manager quotes a value with an apostrophe or quote when saving, so ssh no longer rejects the file with invalid quotes.
- SSH Manager resolves ${HOME} in IdentityFile instead of warning about a missing key.

## tr

### Fixed
- SSH Yöneticisi yapılandırmadaki tek tırnakları ve ters eğik çizgi kaçışlarını ssh gibi okur; tırnaklı alias’lar ve boşluk ya da # içeren yollar doğru görünür.
- SSH Yöneticisi kesme işareti veya tırnak içeren bir değeri kaydederken tırnağa alır; ssh dosyayı artık geçersiz tırnak hatasıyla reddetmez.
- SSH Yöneticisi IdentityFile içindeki ${HOME} değerini çözer; artık anahtar bulunamadı uyarısı vermez.
