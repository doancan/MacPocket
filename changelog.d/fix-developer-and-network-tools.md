## en

### Fixed
- Storage Location now finds the Go module cache when GOPATH was saved with go env -w, instead of showing and moving the default folder.
- The network scan keeps the MAC addresses found in the other ranges when one range fails in the helper, and still shows the error.
- Internet Control lists a connection once even when it is open on two descriptors, and no longer lists closed sockets.
- Projects notice a commit on a branch with a slash in its name, made in another worktree, right away instead of after up to 30 seconds.

## tr

### Fixed
- Depolama Konumu, GOPATH go env -w ile kaydedildiğinde Go modül önbelleğini bulur; varsayılan klasörü göstermez ve taşımaz.
- Ağ taraması, bir aralık yardımcıda başarısız olunca diğer aralıklarda bulunan MAC adreslerini korur ve hatayı yine gösterir.
- İnternet Kontrolü, iki tanıtıcıda açık bir bağlantıyı bir kez listeler ve kapanmış soketleri artık göstermez.
- Projeler, başka bir çalışma ağacında yapılan ve adında eğik çizgi bulunan dal üzerindeki commit'i 30 saniye beklemeden hemen fark eder.
