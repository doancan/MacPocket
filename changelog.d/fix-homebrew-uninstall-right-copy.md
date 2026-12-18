## en

### Fixed
- Removing an app uses Homebrew only for the copy Homebrew installed, so a hand-installed copy with the same name no longer removes the other one.
- Removing an app reads Homebrew’s list again first and stops with a message when it cannot, instead of leaving a cask record behind.

## tr

### Fixed
- Uygulama kaldırma Homebrew’u yalnız Homebrew’un kurduğu kopya için kullanır; elle kurulan aynı adlı kopya artık öbürünü kaldırmaz.
- Uygulama kaldırma önce Homebrew listesini yeniden okur; okuyamazsa cask kaydını geride bırakmak yerine bir mesajla durur.
