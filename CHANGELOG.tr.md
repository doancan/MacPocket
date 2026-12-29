# Değişiklik Günlüğü

MacPocket’teki önemli değişikliklerin hepsi bu dosyada yer alır; CHANGELOG.md’nin Türkçe karşılığıdır. Her sürüm
yalnızca ilgili bölümleri şu sırayla listeler: Features (yeni özellikler), Improved (iyileştirmeler), Changed
(değişiklikler), Fixed (düzeltmeler), Removed (kaldırılanlar), Security (güvenlik). Sürüm başlıkları ve bölüm
adları, sürüm araçları okuyabilsin diye İngilizce kalır.

## Unreleased

## 1.6.4 — December 29, 2026

### Features
- Geliştirici › Ghostty, Ghostty terminalinin config’ini görsel olarak oluşturur ve düzenler: önizlemeyle tema, yazı tipi, pencere, davranış ve kısayollar.
- Ghostty config’inde göründüğü gibi çalışmayan ayarları bulur ve tek tıkla düzeltir.
- Her değişikliği kaydetmeden önce Ghostty denetler, eski dosya yedeklenir ve açık olan Ghostty 1.4 veya sonrası ayarları hemen yeniden yükler.
- Disk Temizleyici Rust projelerinin target klasörünü parça parça listeler; artımlı önbellek silinirken derlenmiş bağımlılıklar kalabilir.

### Improved
- Disk Temizleyici, cargo ya da Rust derleyicisi çalışırken target klasörlerine dokunmaz.

## 1.6.3 — December 24, 2026

### Improved
- Açık MacPocket sayfaları, ekranlar uyurken ölçüm yapmayı bırakıp güç harcamıyor.
- Başka uygulamalar menü, ipucu ve küçük pencere açarken MacPocket daha az işlemci harcar.

### Changed
- Ekran görüntüsü düzenleyicisinde kaydetmek özgün dosyayı korur ve yanına düzenlenmiş bir kopya yazar; yeniden kaydetmek bu kopyayı günceller.

### Fixed
- Görev Yöneticisi ve menü çubuğundaki CPU listesi, kısa süreli programlar dahil işlemciyi kimin kullandığını gösterir ve toplamla tutar.
- İşlemci uyarısı ve sağlık metni, hiçbir liste açık değilken de işlemciyi meşgul eden programları adıyla söylüyor.
- Saklama günü hatalı olan bir ayar dosyası artık pano geçmişini silmiyor.
- Birden fazla sabit bağlantısı olan bir dosyanın küçültülmesi yarıda kalırsa Disk Temizleyici tüm adları geri alır; alamadıklarını adıyla söyler.
- MacPocket yanıt vermezse fanlar, Mac saati değiştirilmiş olsa da otomatiğe dönüyor.
- Eski kodlama kayıtlarını temizlemek, okuyamadığı proje klasörünü içindeki asistan notlarıyla birlikte korur ve bunu söyler.
- Disk Temizleyici’de klasör küçültme, büyük bir dosya karşılaştırılırken de durdurulabilir; o sıradaki dosyanın özgünü kalır.
- Okunamayan çekim geçmişi saklanır, kaydedilemeyen geçmiş ise bildirilir.
- Disk Temizleyici, çift tıklamada bir klasörü iki kez arşivlemez ya da küçültmez; tarama sürerken bunları ve silmeyi başlatmaz.
- Enerji listesi bir programı başladığı andan itibaren gösterir.
- AI kullanımı, hesap ararken kapatılıp yeniden açılırsa oturum açılmış hesapları hemen buluyor.
- Çok parçalı RAR arşivi açılırken diski çıkarılırsa arşiv bozuk demek yerine parçaların okunamadığını söylüyor.
- İçe aktarılan ölçüm ve stres testi seçimleri, birini değiştirdiğinde kaybolmaz.
- Mac saati geri alınınca AI kullanımı, Bluetooth, Wi-Fi taraması, hava durumu ve Disk Temizleyici’nin otomatik kontrolleri sürüyor.
- Komut Çubuğu’na içe aktarılan sabitlenenler, yeni bir şey sabitlediğinde kaybolmaz.
- Disk Temizleyici’nin bir klasör için gösterdiği en büyük girdiler, taramadan ya da küçültmeden sonra güncel.
- En küçük boyutu olan bir pencere, Dock önizlemesinden yerleştirilince ekranın dışına taşmıyor.
- AI Hesabı Ekle: sağlayıcı düğmelerinin hepsi aynı yükseklikte.
- İngilizcede tek olan sayılar “1 events” yerine “1 event” diye yazılıyor.
- Ses Mikseri, Yerel Ağ, Araç Zinciri ve USB sayfalarındaki soluk notlar daha rahat okunuyor.
- Yerel Ağ: dar pencerede bir cihazın ayrıntıları açılınca sayfa artık sıkışmıyor.
- Yerel Ağ: filtreler ve arama alanı dar pencerede artık kesilmiyor.
- Yerel Ağ, yalnız ping’e yanıt vermeyen yönlendirici için artık uykuda olabilir demiyor.
- Menü çubuğundaki saat, Mac uyandıktan veya sistem saati değiştikten sonra dakikayı geç değiştirmiyor.
- İstatistik Çubuğu ayarlarındaki menü çubuğu önizlemesi, Görüntü menüsünü macOS’teki adıyla gösterir.
- Geliştirici sayfaları: “…” düğmesi yanındaki düğmeyle aynı yükseklikte.
- Güç Zamanlaması’nın İngilizcesi Start ve Stop yerine Startup ve Shutdown diyor.
- Güç Zamanlaması: gün düğmeleri dar pencerede artık kenardan taşmıyor.
- Güç Zamanlaması: VoiceOver gün düğmelerini tam gün adıyla okur.
- Bir projenin rozetleri dar pencerede tek satırda kalır: üst üste dizilmek yerine adının altına geçer.
- Geliştirici sayfasındaki Projeler, dar pencerede arama ipucunun tamamını ve özeti tek satırda gösterir.
- Hareketi Azalt açıkken kurulum penceresi ve İstatistik Çubuğu listesi artık yaylanıp kaymıyor.
- Kurulumun son sayfası izin adlarını tam gösterir; düğmeler izin mi isteyeceğini, Sistem Ayarları’nı mı açacağını söyler.
- Metin Kısayolları: henüz kısayol yokken kart sayfanın genişliğini doldurur.
- Pencere Geçişi: iki izin kartı üstten hizalı.
- Sayfa yüklenirken uzantıyı etkinleştirince İnternet Kontrolü artık meşgul kalmıyor.
- İnternet Kontrolü, daha fazla kural eklenemediğinde sessiz kalmak yerine bunu söylüyor.
- Kalıntı taraması, okuyamadığı veya yalnız bir kısmını okuduğu klasörleri söyler.
- Bağlantı temizleme, seçili Instagram fotoğrafını ve Trendyol ile Hepsiburada bağlantılarındaki satıcıyı korur.
- Gece modu, bütün günü gece saydığı Samoa, Tonga ve Kiribati’de artık güneşi izliyor.
- Gece modu, konum ilk denemede alınamazsa yeniden soruyor.
- Raf, içe aktarılan veya sıfırlanan ayarları yeniden başlatmadan hemen kullanır.
- Görev Yöneticisi, bellek sütununun RSS değil süreçlerin ayak izini gösterdiğini söylüyor.
- WeatherAPI günlük tahmini Amerika kıtasındaki yerlerde doğru günleri gösteriyor.
- Walla Walla gibi adı yinelenen bir şehir, hava durumunda seçilince tam adıyla görünüyor.
- Parçalı bulutlu gecede hava durumu ve menü çubuğu güneş yerine ay gösteriyor.
- Tomorrow.io ile açık gecede güneş yerine ay görünüyor.
- macOS genişliğini bildirmeyince Wi-Fi kanalı artık 20 MHz olarak gösterilmiyor.
- Boyutu değiştirilemeyen bir pencere taşınınca artık uygulama reddetti denmiyor.
- Pencere yerleri kaydedilirken ekranlar değişirse 0 pencere kaydedildi demek yerine kaydedilmediğini söylüyor.

## 1.6.2 — December 23, 2026

### Improved
- Görev Yöneticisi’nin sütunları ve görünüm seçimleri artık Tüm Ayarları Sıfırla’ya ve ayar dosyasına dahil.

### Changed
- SSH sayfalarının Türkçe metinleri, MacPocket’ın geri kalanı gibi “sen” diye seslenir.

### Fixed
- Mikrofon ses vermezken veya çıkarılmışken çökme ya da dolu disk artık ekran kaydının tamamını kaybettirmiyor.
- Disk Temizleyici, 128 MB’tan büyük bir dosyayı küçültürken aslının yerine koymadan önce kopyanın tamamını karşılaştırır.
- Ayarları sıfırlamak ya da içe aktarmak, kaldırılan AI Kullanımı hesaplarının API anahtarlarını da siler.
- Disk Temizleyici, tarama sürerken gizlediğin satırları artık göstermez ve temizlemez.
- Eski yedekler daha ileri bir tarih taşıdığında yeni SSH yedeği artık hemen silinmez.
- Eski bir yedek kilitli olduğu için silinemediğinde SSH dosyaları yine kaydedilir.
- RAR arşivi çıkarmak, MacPocket’in başka bir kopyası da arşiv çıkarırken artık ara sıra başarısız olmuyor.
- Ekran görüntüsü düzenleyicisinde kaydettikten sonra da geri alabilirsin; yanlış bir işaret kalıcı olmaz.
- Mikrofon ara sıra atlasa veya saati biraz farklı işlese de uzun ekran kayıtlarında ses artık görüntüden kaymıyor.
- Parlaklık ve ses, yeni uyanan monitöre de ulaşıyor; gece modu eski parlaklığı artık gündüz seviyesi sanmıyor.
- Homebrew otomatik güncellemesi, sürerken açtığın uygulamayı ya da seçimini kaldırdığın paketi atlar.
- Uyarılar, hatalar, ölçüm değerleri ve Görev Yöneticisi’ndeki büyüme açık görünümde rahat okunuyor.
- Tüm saatler 24 saat düzeninde yazılıyor (17:05 gibi); Mac 12 saat düzenine ayarlı olsa da.
- RAR çıkarmada sorun arşivde değilse MacPocket arşive bozuk demek yerine neyin ters gittiğini söylüyor.
- AI Kullanımı yüzdeleri uygulamanın geri kalanı gibi Türkçe düzende yazıyor: %28.
- Komut Çubuğu, seçili satırda çalışan tuşları gösteriyor: düz metin yapıştırma ve Finder’da gösterme gibi.
- İngilizce arayüzde simülatör ve zamanlanmış güç olaylarının kapatma etiketi ile bağlı olmayan ses aygıtlarının etiketi düzeltildi.
- Uykudan sonra geç yanıt veren monitör artık bir kez de yazılımla karartılmıyor.
- MacPocket, monitör parlaklığını değiştirdikten hemen sonra kapanınca monitör artık kısık kalmıyor.
- Fare sayfasındaki kartlarda etiketler ve denetimler aynı hizada.
- Geliştirici sayfasında projelerin rozetleri dar pencerede de okunuyor.
- Ekran kaydının duraklat ve durdur düğmeleri daha okunaklı ve tıklaması daha kolay.
- Dosyası zamanında kapatılamayan ekran kaydı artık sonradan silinmiyor.
- Hareketi Azalt açıkken ayrıntı panelleri ve ekran görüntüsü önizlemeleri kaymadan beliriyor.
- Kulaklık ayrılınca seçilen seviyeden zaten daha kısık olan hoparlörün sesi artık yükseltilmiyor.
- Görev Yöneticisi özeti dar pencerede de her değeri eksiksiz gösteriyor.
- Görev Yöneticisi’nin Tür sütunu İngilizcede “Background” yazısını eksiksiz gösteriyor.
- Çöp Sepeti her yerde Finder’daki adıyla geçiyor; “Çöp Kutusu” ve “Çöpe Taşı” kalktı.
- VoiceOver ile pano sayfasındaki her satırda kopyalama, sabitleme ve silme yapılabiliyor.
- VoiceOver, pano panelinde ve Komut Çubuğu’nda ok tuşlarıyla geldiğin satırı okuyor.
- Kilitli Anahtar Zinciri yüzünden API anahtarı bir kez okunamayınca hava durumu kendiliğinden güncellenmeyi artık bırakmıyor.
- MacPocket bir güncelleme sırasında kapanınca Mac Durumu widget’ı onu artık çalışıyor göstermiyor.
- On bir dakikadan uzun süre hiç değişmeyen bir kaydın GIF’i artık tam süresini koruyor.
- İnternet Kontrolü, ayarlar sıfırlanınca ya da içe aktarılınca filtre eski kuralları uyguluyorsa bunu söyler.
- Ayarları sıfırlamak ya da içe aktarmak, yeni cihaz takibi dahil LAN Tarayıcı’ya hemen yansır.
- Araçların canlı çıktısında çok uzun satırlardaki Türkçe harfler artık bozuk görünmüyor.
- Bakım, içe aktarılan görev seçimini sonradan değiştirdiğinde de korur.
- Ayarları sıfırlamak, Müzik’in açılmasını engelleyen seçeneği yeniden başlatmadan kapatır.
- Projeler, dala bağlı olmayan HEAD’inde hiçbir dalda olmayan commit’ler bulunan depoyu artık temiz göstermez.
- Kitaplık klasörü başka bir diske bağlantıysa Raf’a yapıştırılan görseller artık kaybolmuyor.
- Bir klasör küçültülürken, sabit bağlantılarından biri salt okunur bir klasörde olan dosya artık ikiye bölünmez.
- Bir klasör küçültülürken sıkıştırılmış kopya karşılaştırma için tam okunamazsa özgün dosya korunur.
- Token içerebilen Simülatör bağlantıları ve push içerikleri artık ayar dosyasına yazılmaz.
- SSH yedeği alınırken yedeğe kopyalanamayan dosyalar adlarıyla gösterilir.
- Okunamayan SSH yedekleri, her şey silinmiş gibi görünen bir karşılaştırma yerine nedenini gösterir.
- Bir ekranı çıkarıp hemen geri takınca pencereler yerine dönüyor ve kayıtlı yerleri artık kaybolmuyor.
- Pencere Yerleşimi, küçülemeyen bir pencereyi eski ekranının kenarında bırakmak yerine küçük ekrana taşıyor.
- Önceki konuma döndürme, pencerenin eski ekranı artık bağlı değilse onu görünür bir ekranda tutuyor.

## 1.6.1 — December 23, 2026

### Features
- Üç farklı boyuttaki yeni Mac Durumu widget’ı, seçtiğin ölçümleri halka, çubuk, eğilim ya da sayı olarak gösterir.
- Ekran görüntüleri ve kayıtlar düzenleyiciden, geçmişten ve son kayıttan paylaşılabilir.
- Pano Geçmişi, sağ tık menüsünden kopyalanan bağlantıyı tarayıcıda açar, kopyalanan görseldeki metni kopyalar; panelde ⌘O bağlantıyı açar.
- Komut Çubuğu ekran kaydını başlatır, durdurur, duraklatır ve sürdürür; Uyanık Tut’u durdurur.
- Son ekran kaydını Ekran Kaydı sayfasından GIF olarak kaydet; video yerinde kalır.
- Ses Mikseri’ndeki Tümünü Sıfırla, şu an ses kullanmayanlar dahil, değiştirdiğin tüm uygulamaları sıfırlar.

### Improved
- Ekran kaydı ya da GIF bitince çıkan mesajda Finder’da Göster düğmesi var; sayfadan kayıt klasörü de açılıyor.

### Fixed
- Disk Temizleyici’de bir proje arşivini silmeden önce artık sorulur ve silindiği bildirilir.
- Pano Geçmişi’nde eşleşme bulamayan arama ya da tür artık geçmişin boş olduğunu söylemez; Aramayı Temizle tüm öğeleri yeniden gösterir.
- Pano geçmişi, İngilizcede kopyalanan web adreslerini artık Connection yerine Link olarak adlandırır.
- Pano Geçmişi panelinde bir öğeyi silince ya da sabitleyince seçim ilk satıra atlamaz; art arda ⌘⌫ sıradaki öğeyi siler, başka bir öğeyi değil.
- Komut Çubuğu, yüzde işareti sayının önünde olduğunda da parlaklığı ayarlar: “parlaklık %50”.
- Hosts Dosyası’nda kaydedilmemiş değişiklik varken önceki hali geri yüklemeden önce artık sorulur.
- Yerel Ağ, penceresi küçültülmüşken veya arkada kalmışken seçili cihaza ping göndermeyi durdurur.
- Monitörün parlaklığı, kontrastı ve ses düzeyi artık yalnız durunca değil, sürgüyü sürüklerken de değişir.
- Sessize alınmış bir monitörün ses düzeyini sürüklemek sesini yeniden açar.
- Başlayamayan ya da sorunla biten bir kayıt, kısayolla başlatıldığında da nedenini kullandığın uygulamanın üzerinde söyler.
- Kayıt sırasında çıkarken o ana kadar kaydettiğin kısmın saklanacağı söylenir.
- GIF kaydı bittiğinde kayıt klasörü yoksa video Filmler klasöründe saklanır ve MacPocket yerini söyler.
- GIF oluşturulamadığında mesaj hata kodu yerine nedeni sözcüklerle söyler.
- Disk dolduğunda ya da uygulama çöktüğünde yarıda kesilen ekran kaydı yine açılır; genellikle yalnız son saniyeleri eksik olur.
- VoiceOver, düzenleyicinin renk, kalınlık ve seçili aracını ve önizlemenin tüm işlemlerini okuyor; görüntü boyutu okunaklı.
- Ekran görüntüsü düzenleyicisini kapatırken veya MacPocket’ten çıkarken kaydedilmemiş düzenlemeler kaybolmuyor, önce soruluyor.
- Alınamayan veya kaydedilemeyen ekran görüntüsü ekranda bildiriliyor; İzin ver düğmesi Sistem Ayarları’nı açıyor.
- Uyku veya ekran değişikliği kaydı böldüğünde çekim korunuyor; Düzenle, başka bir çekim sürerken önizlemeyi kapatmıyor.
- Tüm ayarları sıfırlarken silinecek hesaplar, kurallar ve kayıtlı girdiler artık tek tek belirtilir.
- Ayarları içe aktarmak mevcut ayarların yerine geçmeden önce onay ister.

## 1.6.0 — December 23, 2026

### Features
- Finder’da bir RAR arşivine çift tıkla ya da sağ tıklayıp Arşivi Çıkar’ı seç; dosyalar MacPocket açılmadan arşivin yanına çıkar.
- Logitech farelerin hareket, kaydırma modu ve diğer ek tuşlarına, Logitech yazılımı olmadan eylem atanabilir.
- Kaydırma yönü, hızı, yumuşaklığı ve diğer kaydırma ayarları uygulamaya göre değişebilir; fare tuşlarıyla aynı uygulama profillerinde.
- Fare tuşu profilleri uygulamaları simgeleriyle listeler, şu an geçerli profili gösterir; kapatılabilir, kopyalanabilir, açık uygulamadan eklenebilir.
- Ekran kayıtları tıkladığın yerde bir halka gösterebiliyor; alan, pencere ve tam ekran kayıtlarında çalışır.
- Ekran kayıtları kayıt çubuğundan ya da sayfadan duraklatılıp sürdürülebiliyor; duraklatılan süre dosyaya girmez.
- Ekran kayıtları sürekli dönen GIF olarak kaydedilebiliyor; GIF kayıttan sonra en fazla 960 piksel genişlikte, saniyede 15 kareyle ve sessiz hazırlanır.
- Ekran görüntüsü çekmeden önce 3, 5 ya da 10 saniye beklenebilir; menüler ve üzerine gelinen durumlar önce açılabilir.
- Ekran görüntüsünün önizleme kartındaki ve düzenleyicideki Metni Kopyala, görüntüdeki yazıyı panoya alır.
- Ekran görüntüsü düzenleyicisi: dikdörtgen aracı bir alanı seçilen renk ve kalınlıkta çerçeveler.
- Ekran görüntüsü düzenleyicisi: kırpma aracı yalnız sürüklediğin alanı bırakır; geri alınca kalanı geri gelir.
- Ekran görüntüsünde hızlı kopyalama: her çekim panoya kopyalanır, önizleme kartı yerine köşede kısa süre görünür ve kendiliğinden kapanır.
- Ekran görüntüleri seçili klasöre, her çekimden sonra sorulan bir yere kaydedilebiliyor ya da hiç kaydedilmeyebiliyor.
- Ayarlar’daki arama, araç sayfalarındakiler dahil tek tek ayarları Türkçe ya da İngilizce adıyla bulur, açıp işaretler; Komut Çubuğu da bulur.
- Kısayol kaydediciler artık diğer MacPocket araçlarının tuşlarını yakalıyor, onları kullanan aracı söylüyor ve macOS da kullanıyorsa uyarıyor.
- Ekran görüntüsü kısayolları varsayılana döndürülebiliyor; yanındaki uyarı, tuşları macOS’un mu yoksa bir ekran görüntüsü uygulamasının mı tuttuğunu söylüyor.

### Fixed
- Fare sayfası fare bulamadığında, Bluetooth faresi gizliyken bağlı fare yok demek yerine Bluetooth izni ister.
- Fare tuşları sen bir eylem seçene kadar değişmez; Geri ve İleri, uygulamanın kendi komutunu ya da farenin geri ve ileri tuşunu kullanır.
- Ekran görüntüsünden sonra odak MacPocket’te kalmaz, kullandığın uygulamaya döner.
- Ekrandan Al, 5K ekranın tamamı gibi büyük seçimlerde küçük yazının çoğunu atlamak yerine onu da okuyor.
- Uyanık Tut, saatlerin değiştiği günlerde seçilen bitiş saatini doğru gösteriyor.
- Hava durumu paneli son güncelleme saatini 24 saat biçiminde gösteriyor.
- Otomasyon süre sınırı menüsü, içe aktarılan bir sınırı boş kalmak yerine gösteriyor.
- Ayarları içe aktarmak veya sıfırlamak, diske kaydı kapatsa da kayıtlı pano geçmişini silmiyor; yalnız seçeneği kendin kapatınca siliniyor.
- Fan hızları, ekran parlaklığı, hava durumu, İnternet Kontrolü, yerel ağ tarayıcısı ve diğer araçlar, içe aktarılan veya sıfırlanan ayarları artık korur.
- Masaüstü Düzenleme’nin ayrılan dosyaları ve Night Shift’in kayıtlı durumu bu Mac’te kalır: dışa aktarma, içe aktarma ve Sıfırla onlara dokunmaz.
- Hız testini başlatır başlatmaz iptal etmek artık testi durduruyor; kaydedilen ekran görüntüleri diğer dosyalar gibi okunabilir.
- Benchmark, çekirdek etkinlik görünümü sıfır boyutta gösterildiğinde artık kapanma riski taşımıyor.
- Başka programların çıktısını okuyan araçlar, Mac o anda çok meşgul ya da uykudaysa artık boş veya yarım sonuç göstermiyor.

## 1.5.9 — December 22, 2026

### Features
- Komut Çubuğu hesapları, yüzdeleri ve uzunluk, ağırlık, sıcaklık, veri boyutu ve süre dönüşümlerini ilk satırda yanıtlar; Return sonucu kopyalar.
- Hash aracı dosyayı doğrular: dosyayı bırak veya seç, MD5, SHA-1, SHA-256, SHA-512 özetlerini gör, sayfada yayımlanan değerle karşılaştır.
- Görev Yöneticisi, sağ tık menüsünden seçilen süreç bitene kadar Mac’i uyanık tutar; Uyanık Tut hangi süreci beklediğini gösterir.
- Ekran Kaydı tam ekranı, sürükleyerek seçtiğin bir alanı ya da tek bir pencereyi kaydeder; seçim ekran görüntüsündeki gibi yapılır, kısayol son seçimi kullanır.

### Fixed
- Pano Geçmişi, okuyamadığı kayıtlı geçmişin üzerine artık yeni kopyaları yazmaz; sabitlenen öğeler okunabilene kadar korunur.
- Pano Geçmişi, büyük bir kayıtlı geçmişi okurken MacPocket'in açılışını artık bekletmez.
- Depolama Konumu, GOPATH go env -w ile kaydedildiğinde Go modül önbelleğini bulur; varsayılan klasörü göstermez ve taşımaz.
- Ağ taraması, bir aralık yardımcıda başarısız olunca diğer aralıklarda bulunan MAC adreslerini korur ve hatayı yine gösterir.
- İnternet Kontrolü, iki tanıtıcıda açık bir bağlantıyı bir kez listeler ve kapanmış soketleri artık göstermez.
- Projeler, başka bir çalışma ağacında yapılan ve adında eğik çizgi bulunan dal üzerindeki commit'i 30 saniye beklemeden hemen fark eder.
- Bağlı bir ağ paylaşımı yanıt vermediğinde menü çubuğu değerleri ve kaynak uyarıları artık donmaz.
- Süreç listesindeki CPU yüzdeleri hızlı bir yenilemeden sonra artık sıçramıyor.
- Kapatma Koruması, Uygulama Dondurucu, Ekran Kaydı ve Uyanık Tut kuralları içe aktarılan ya da sıfırlanan ayarları hemen uygular.
- Tüm Ayarları Sıfırla, Hava Durumu menü çubuğu öğesini ilk kurulumdaki gibi açık bırakır.
- Unutulan Süreçler, Pano Geçmişi, Ekran Görüntüsü, fare ile izleme dörtgeni araçları ve diğerleri, içe aktarılan veya sıfırlanan ayarları artık korur.
- Uygulama Dondurucu, dondurulan uygulamaların kaydını bu Mac’te tutar: Sıfırla uygulamalar donukken onu silmez, dışa ve içe aktarma onu taşımaz.
- İngilizcede tek adetlik sayılar doğru yazılıyor (1 görev seçili, 1 açık dosya, 1 öğe kaldırıldı).
- Kısayol kaydedici, kısayol kaydedilince veya kayıt iptal edilince değiştirici tuş uyarısını artık göstermeye devam etmiyor.
- Dolu rafa görsel yapıştırınca artık rafın dolu olduğu söyleniyor.
- Uyanık Tut otomasyonundaki uygulama uyarısı, sonraki başarılı seçimle kayboluyor.
- Aynı uygulamayı Kapatma Koruması veya Uygulama Dondurucu'da iki kez seçmek tek satır ekliyor; kaldırırken ikinci satır da gitmiyor.
- Yüklenirken ayrıldığın hava durumu kaynağına dönünce boş panel ve kapalı Yenile düğmesi görünmez; kaynak hemen yüklenir.
- Otomatik Sistem Verisi işi sürerken geçmişi hatırlamayı kapatmak silinen geçmişi geri getirmez; geçmiş silinemezse bu artık bildirilir.
- Yanıt vermeyen bir uygulamada basılan pencere kısayolları sonradan her konumu tek tek oynatmaz; pencere son basışın yerinde kalır.

## 1.5.8 — December 22, 2026

### Fixed
- AI Kullanımı, MacPocket’in daha yeni bir sürümünden gelen bir hesap içerdiğinde (örneğin sürüm düşürüldükten sonra) hesaplarını ve ayarlarını korur.
- Bluetooth Pilleri, modülü bir okuma sürerken kapatıp açtığında artık üst üste binen okumalar başlatmaz.
- Alan Haritası’nın yinelenen dosya aramasındaki ilerleme çubuğu yalnızca ileri gider.
- Fan yardımcısı durdurulduğunda, o anda elle bir hız ayarlanıyor olsa bile fanlar sisteme geri bırakılır.
- Sistem Verisi, Homebrew temizlik boyutunu Homebrew'un yazdığı birimlerle gösterir; Homebrew sayfasındaki değerle aynıdır.
- Sistem Verisi, Homebrew’un kurulum günlüklerini toplamlarında ve temizlik planında artık iki kez saymaz.
- Ağ hızı ve toplamları bağlantı kopup geri geldiğinde artık sıçramıyor ve çok hızlı aktarımları eksiksiz sayıyor.
- Gece modu, yavaş yanıt veren bir harici ekran varken kapatıldığında MacPocket’in kısa süre donmasına yol açmaz.
- Pano Geçmişi, hiçbir ekran bağlı değilken kısayolu kullanıldığında artık çökmüyor.
- Sistem Verisi, Ollama, Rancher Desktop ve Podman klasörlerini artık kaydedilmiş bir raporda da açıklanamayan klasör olarak silmeye sunmuyor.
- Güç Merkezi’nin Geçmiş bölümü, çökme güç günlüğünü satır ortasında kesse bile sonraki ölçümü kaybetmez.
- Güç Merkezi’nin Geçmiş bölümü, okuma başlarken yenilediğinde ya da bölümden çıktığında Mac’in güç günlüğünü okumayı hemen bırakır.
- Kapatma Koruması, bir kısayoldan diğerine geçtiğinde ⌘W ya da ⌘Q için başlayan yeni basılı tutmayı artık iptal etmez.
- SSH, yarım kalan bir yedek içe aktarımından sonra aynı yedeği her açılışta yeniden kopyalamaz.
- Pencere Yerleşimi kapatıldığında süren pencere geri yükleme işlemi durur; modül kapandıktan sonra hiçbir pencere taşınmaz.
- Menü Çubuğu Düzenleyici kapatıldığında çalışan uygulamaların menü çubuğu simgelerini taramayı bırakır.
- Sistem Verisi geçmişi otomatik taramanın ve Kestirmeler’in kaydettiklerini korur; Neyin değiştiğini hatırla kapatılınca silinen geçmiş geri gelmez.
- İşlemci, ağ ve disk değerleri uyanma ya da elle yenilemenin hemen ardından sıçramaz, ağ ve disk hızları uyku süresinin ortalamasını göstermez.
- Pencere Geçişi, Command-Tab’i devralırken veya geri verirken (örneğin İstisnalar’daki bir uygulama öne gelince) artık menüleri ve diğer kısayolları dondurmaz.
- Pencere Yerleşimi kısayolları, öndeki uygulama yanıt vermezken MacPocket’i artık dondurmaz; art arda basışlar yine sırayla uygulanır.

## 1.5.7 — December 19, 2026

### Features
- Pencere Geçişi’nde 1–9 rakam tuşlarıyla ilk dokuz pencereye geçebilirsin; bu kartlarda numaraları görünür.
- Pencere Geçişi’nde kaydırarak seçimi değiştirebilir, orta tıkla pencereyi kapatabilir, sağ tıkla pencere eylemlerini açabilirsin.
- Pencere Geçişi’nde ipucu satırındaki tuşla listeyi tek uygulamaya, Shift ile ekrandaki masaüstlerine ya da bu ekrana daraltabilirsin.

### Improved
- Pencere Geçişi araması en iyi eşleşmeleri başa koyar ve uygulamaları vsc gibi baş harflerle bulur; Komut Çubuğu da baş harflerle bulur.
- Pencere Geçişi, Space veya pencereler değişince ve Mac uyanınca listesini birkaç saniye sonra yeniler; o an yaptığın hızlı geçiş taramayı beklemez.
- Pencere Geçişi açılırken değişmemiş pencerelerin önizlemelerini yeniden kullanır ve onları sonra yeniler; büyük önizleme daha çabuk görünür.
- Pencere Geçişi, Uygulama Dondurucu ya da başka bir araç uygulamaları duraklatınca daha hızlı açılır; pencereleri listelerken onları beklemez.
- Pencere Geçişi pencereleri pencere başına yarı sayıda Erişilebilirlik isteğiyle listeler; çok pencere açıkken daha hızlı açılır.
- Pencere Geçişi yerel pencere sekmelerini yalnız bunları taşıyabilen pencerelerde arar; pencereleri daha hızlı listeler.
- Pencere Geçişi, Tab’a basılı tutarken büyük önizlemeyi yalnızca durduğun pencere için alır, geçtiği her pencere için almaz.
- Görev Yöneticisi süreçleri adlandırırken her biri için diske sormadığından her yenilemede daha az zaman harcar.

### Fixed
- Pencere Geçişi, bir geçişten hemen sonra yeniden geçtiğinde seni önceki pencereye döndürür.
- Pencere Geçişi, arama daha az ve daha büyük kart bıraktığında önizlemeleri büyük boyutta yeniden alır; önizlemeler artık bulanık görünmez.
- Pencere Geçişi, duran imlecin altına bir kart kaydığında klavyeyle seçtiğin pencereyi korur; üzerine gelmek yalnız imleç hareket edince seçer.
- Pencere Geçişi, seçtiğin pencereyi öne getiremediğinde nedenini ayarlarında bırakmak yerine kısa bir mesajla gösterir.
- Pencere Geçişi, bir uygulamayı geçiş panelinden gizleyip Esc’ye bastığında o uygulamayı yeniden göstermez.
- Pano Geçmişi, hariç tuttuğun bir uygulamadan kopyalanan bağlantıyı bağlantı temizleme açıkken bile olduğu gibi bırakır.
- Pano Geçmişi, modül durmuşken diske kaydetme kapatıldığında kayıtlı öğelerini korur.
- Kapatma Koruması çift basışı yalnızca aynı uygulamada sayar; bir uygulamada, sonra başka birinde basılan ⌘Q ikincisini artık kapatmaz.
- Kapatma Koruması, tuş izleme yeniden başladığında tekrar bas ipucunu ekranda bırakmak yerine gizler.
- Ekran Görüntüsü, aylık Masaüstü klasörlerini her bölgede 2026-12 diye adlandırır; Japon ya da Budist yılı kullanmaz.
- Ekran Görüntüsü, Masaüstü’nü düzenledikten sonra Çöp Sepeti’nden sildiğin çekimler için Geri Al’ı artık göstermez.
- Port Yöneticisi, otomatik yenileme sürerken Durdur’a bastığın konteyneri ya da sunucuyu durdurduktan sonra listede göstermez.
- Görev Yöneticisi kendini başka bir programla değiştiren süreci yeni yoluyla listeler ve sonlandırabilir.

## 1.5.6 — December 18, 2026

### Features
- Ses Çıkışı, aygıt bağlanınca en çok tercih ettiğin hoparlöre veya mikrofona geçer; hiç kullanmadığın mikrofonları atlayabilir.
- Bluetooth paneli, bağlı olmayan eşleşmiş aygıta tek tıkla bağlanır; bağlı aygıtın bağlantısını menüsünden ya da İstatistik Çubuğu’ndan keser.
- Pano Geçmişi’ne yapıştırma yığını eklendi: birkaç şeyi kopyala, sonra her kısayola basışta kopyaladığın sırayla yapıştır.
- Pano geçmişi sayfadan, menü çubuğundan, panelden ya da Kestirmeler’den 15 dakika, 1 saat veya sonraki kopya için duraklatılabilir.
- Pano paneli seçili öğeyi ⌘Y ile tam gösterir: uzun metni, görselin tam boyunu ya da kopyalanan tüm dosyaları.
- Pano Geçmişi, kopyalanan anahtar ve belirteçleri gizlenmiş gösterir, diske hiç kaydetmez ve 2 dakika sonra siler.
- Uyanık Tut, çalışan süreye Güç Merkezi, Genel Bakış ve menü çubuğundan durdurmadan 15 dakika veya bir saat ekler.
- Kestirmeler, Mac’i belirli dakika ya da durdurana kadar uyanık tutabilir, bunu durdurabilir ve Görev Yöneticisi’ni ya da Homebrew’u doğrudan açabilir.
- Ayarlar › Kısayollar her MacPocket kısayolunu araca göre listeler, tuşlar paylaşıldığında ya da macOS kullandığında uyarır ve her birinin ayarlandığı yeri açar.
- Menü çubuğu paneli; çıkışı değiştirmek, mikrofonu susturmak ve üç uygulamanın sesini ayarlamak için bir Ses sekmesi gösterebilir.
- Görev Yöneticisi bir süreç bitince bildirim gönderebilir: sağ tık menüsünden Bitince Bildir’i seçin, bildirim sürecin ne kadar çalıştığını da söyler.
- Pratik Araçlar’a iki rengin WCAG kontrast oranını ölçen ve AA ile AAA eşiklerini işaretleyen bir Kontrast Denetleyici eklendi.
- Pratik Araçlar’a yazarken eşleşmeleri ve grupları listeleyen, çok uzun süren desenleri durduran bir Regex Test Aracı eklendi.
- Görev Yöneticisi'nde her sürecin çalışma klasörünü gösteren isteğe bağlı bir Klasör sütunu var; iki `bun` ya da `node` süreci projesinden ayırt edilebilir.
- Görev Yöneticisi'nin sağ tık menüsü sürecin tam komut satırını kopyalar ve çalışma klasörünü terminalde ya da düzenleyicide açar.
- Görev Yöneticisi seçili süreci Delete ile sonlandırır (Option-Delete zorla sonlandırır); sağ tık menüsü programın yolunu kopyalar.
- İsteğe bağlı bir ayar, terminalde başlatılıp iki dakikayı geçen derleme, test ya da paket kurulumu bitince bildirim gönderir.
- Ekran Kaydı seçtiğin mikrofonu kaydeder; mikrofon izni kapalıysa sesin olmadan başlamak yerine bunu söyler.
- Ekrandan Al’a, imlecin çevresindeki kenarlar arasını ya da sürüklenen alanı punto ve piksel olarak ölçen bir cetvel eklendi.
- Ekran Görüntüsü, 1, 3 veya 7 günden eski çekimleri Masaüstü’nden aylık klasörlere ya da Çöp Sepeti’ne taşıyabilir; Geri Al ile geri koyar.
- Ayarlar › Genel, MacPocket’in kendi kullandığı belleği ve işlemciyi, kaç modülün açık olduğunu gösterir.
- Yıldızladığın araçlar kenar çubuğunun başında kendi Favoriler bölümünde, yıldızladığın sırayla görünür; sürükleyerek sırala.
- Simülatörler bir cihazın açık ve koyu ekran görüntüsünü tek adımda alır, ardından cihazın kendi görünümünü geri koyar.
- Başlangıç Öğeleri programların imzacısını gösterir; imzasız programları, komut dosyalarını, olağan dışı klasörleri ve kalıntıları ayrıca süzer.
- Stres testi son 10 sonucunu yeniden başlatmadan sonra da saklar; her biri kararlılık, hatalı okuma ve en yüksek sıcaklıkla kopyalanabilir.
- Hava durumu sıcaklığı, rüzgârı, basıncı, yağışı ve görüşü bölgenin birimleriyle ya da seçilen sistemle gösterir; saatlik tahmin yağış olasılığını da gösterir.
- Pencere Yerleşimi, bir ekran takılıp çıkarılınca pencereleri bağlı ekranlarla bulundukları yere geri koyar; istersen elle kaydedip geri yükler.
- Menü çubuğu öğesine sağ tıklayınca öndeki pencere için Pencere Yerleşimi’nin boyut hazır ayarları sunulur.
- Pencere Yerleşimi, öndeki pencereyi 1280 × 800 gibi tam bir boyuta ya da kendi boyutuna kısayolla veya sayfasından getirir.

### Improved
- Bağlantı tanısı oturum isteyen ağları fark eder, interneti kopuk saymadan önce ikinci sağlayıcıyı dener, yavaş ya da değiştirilmiş DNS yanıtlarını belirtir.
- Fan denetimleri sabit ayarın her fandan istediği hızı gösterir; sıcaklığa göre modunda Sessiz, Dengeli ve Serin eğrileri sunar.
- Portlar ve Projeler, projede çalışıp web sayfası döndüren her yerel sunucuya Aç sunar; Uvicorn, Gunicorn, Laravel, Hugo, Phoenix ve Spring Boot’u tanır.
- İlk açılış MacPocket’ı ne için kullanacağını sorar, yalnız o araçların gerektirdiği izinleri ister ve çalışan kısayollarını gösterir.
- Pratik Araçlar’ın zaman damgası dönüştürücüsü saniye seçiliyken milisaniye damgasını okur, bunu söyler ve ondalık virgülü kabul eder.
- Görev Yöneticisi'nin alt satırı satır ve süreç sayısını kısaca gösterir; neyin okunup neyin okunamadığı ipucunda yazar.
- Güç Merkezi’ndeki Uyku Engelleri, MacPocket’in kendi Uyanık Tut satırlarında Durdur düğmesi gösterir.
- Komut Çubuğu uzun bir pano geçmişiyle daha çabuk açılır ve yazarken gecikmez.
- MacPocket diskte yaklaşık 60 MB daha az yer kaplar; her güncelleme yaklaşık 9 MB daha az indirir.
- Birden fazla ekranda alan ve pencere görüntüsü tüm ekranları aynı anda dondurur ve seçimi daha çabuk gösterir.
- Kaydedilen ekran görüntüsü önizlemesi kapanınca artık bellekte kalmıyor; son çekimi sabitlemek onu dosyasından okur.
- Raf’a öğe eklemek, kaldırmak veya sabitlemek yalnızca yeni dosyaları denetler; uyuyan ya da ağdaki diskteki dosyalar Raf’ı artık takılttırmaz.
- Ses Mikseri, sayfası kapalıyken ve hiçbir uygulamanın sesi değiştirilmiyorken ses uygulamalarını her saniye okumayı bırakır.

### Changed
- Uyanık Tut, birbiriyle çelişebilen iki anahtar yerine tek bir ekran seçimi sunar: açık kalsın, birkaç dakika boşta kalınca kapansın ya da macOS ayarına uysun.
- Hava durumu birimleri artık bölgeyi izler, ABD'deki kullanıcılar °F ve mph görür; Ayarlar'dan Metrik ya da ABD seçilebilir.
- Sağlık, 0–100 puan yerine kararını ve konuları gösterir; menü çubuğu öğesi dikkat isteyen konuları sayar.
- Uygulamalar › Uygulama Kalıntıları seçilen öğeleri kalıcı olarak silmek yerine Çöp Kutusu’na taşır ve taşıyamadığı her öğeyi adıyla söyler.
- Sistem İzleme’nin ilk sekmesinin adı, diğer sayfalardaki gibi Genel Bakış.
- Gece modu tam ekran videoyu yalnız akşam geçişi başlayınca arar; bu yüzden gündüz video oynarken Duraklatıldı yerine Gündüz gösterir.

### Fixed
- Projeler, squash ya da rebase ile birleşmiş dalları artık push bekleyen saymaz; bunlar ayrı bir birleşmiş dal rozetiyle gösterilir.
- APFS bölümleri tek bir kapsayıcıyı paylaşan sürücü, boyutunu ve boş alanını her bölüm için ayrı ayrı değil bir kez gösterir.
- Disk Temizleyici’nin Otomasyon sekmesi, bildirimler kapalıyken de son otomatik temizliğin sonucunu, başarısız ve uygulaması açık diye atlanan öğelerle gösterir.
- Bluetooth Pilleri, bağlı aygıt yok demek yerine Bluetooth’un kapalı olduğunu söyler ve ayarlarını açar.
- Disk Temizleyici, yeniden tarayınca veya satırlarından birini gizleyince açık onayı kapatır; onayladığının yalnız bir kısmını silmez.
- Disk Temizleyici, otomatik temizlikler ve Kestirmeler aynı öğeyi aynı anda kaldırmaz; sonraki hata göstermek yerine onu atlar.
- Disk Temizleyici, taranan klasörün yerinde aynı adlı başka bir disk takılıysa hiçbir şey silmez ve bunu söyler.
- Disk Temizleyici, açamadığı bir klasörü silinecek bir şey kalmadı diye değil, izin hatası olarak bildirir.
- Panoyu belirli bir süre sonra temizleme, bir görsel kaydedilirken kopyalanan parola gibi geçmişin almadığı sonraki bir kopyayı artık silmiyor.
- Kodlama oturum kayıtları silinirken son 24 saatte değişen oturumlar kalıyor; terminalde açık bir oturum kaldığı yerden sürdürülebiliyor.
- Disk Temizleyici, macOS aynı anda başka yerde yer açtığında bir temizlik komutuna öğenin tuttuğundan fazla boşalan alan yazmaz.
- Disk Temizleyici, bir temizlik komutunun gerçekten açtığı alanı gösterir; disk ölçümü geç güncellendiğinde yer açılmadı demez.
- Ekranlar, yansıtma değişikliği onaylanmayınca tüm ekranları yansıtmak yerine her ekranın önceki yansıtma durumunu geri getirir.
- İndirme her sayfada ve menü çubuğu panelinde mavi, yükleme turuncu; yükleme artık hata gibi okunan kırmızı değil.
- Sürücü kartları boş alanı Finder gibi boşaltılabilir alanla gösterir, Genel Bakış’la uyuşur ve temizleyiciyi yalnız çubuk turuncuya dönünce önerir.
- Reddedilen çıkarma nedenini söyler, diski tutan uygulama yoksa Spotlight’ı veya Time Machine’i gösterir ve engelleyen uygulama kapanınca kalkar.
- Çıkarma, macOS bir dakika yanıt vermezse vazgeçer, diskin hâlâ bağlı olabileceğini söyler ve sürücüleri listelemeyi sürdürür.
- Görev Yöneticisi uzun süreç adlarını 31 karakterde kesmek yerine tam gösterir, sığmayan adları da ortadan kısaltır.
- Sağlık, dikkat isteyen tek bir konu olduğunda onun yanında Sağlıklı yerine Dikkat der.
- Kaldırması yönetici parolası isteyen bir Homebrew uygulaması, hata vermek yerine parolayı MacPocket içinde sorar.
- Uygulama kaldırma Homebrew’u yalnız Homebrew’un kurduğu kopya için kullanır; elle kurulan aynı adlı kopya artık öbürünü kaldırmaz.
- Uygulama kaldırma önce Homebrew listesini yeniden okur; okuyamazsa cask kaydını geride bırakmak yerine bir mesajla durur.
- Kurulum dosyaları artık şifreli veya bağlı disk görüntülerini listelemez ve silmeden önce dosyaların adlarını gösterir.
- Kurulum dosyaları, İndirilenler veya Masaüstü okunamadığında orada hiçbir şey yok demek yerine bunu söyler.
- İnternet Kontrolü’nde imzalı bir uygulamanın kuralı, Electron ve Chromium uygulamalarının ağ işini yaptığı kendi yardımcı süreçlerini de kapsar.
- İnternet Kontrolü, filtre açıkken değişen kuralları kapatıp açmaya gerek kalmadan yeni bağlantılara uygular.
- Kalıntılar, sekme değiştirince seçili öğeleri Çöp’e taşımayı sürdürür; durdurulan taşıma kaç öğenin taşınmadığını söyler ve onları seçili tutar.
- İngilizce arayüzde Pencere Geçişi'nin görünüm seçeneği On yerine Light yazar, açılmış simülatör de On yerine Running olarak işaretlenir.
- Bakım yönetici parolasını kendi penceresinde sorar, bu adımları durdurabilir, başarısız olanın nedenini gösterir ve durdurulanı durduruldu diye kaydeder.
- Bakım, başka bir araca geçince çalışmayı sürdürür: sonuçları ve son çalıştırma tarihleri kaydedilir, bu sırada ikinci bir çalışma başlamaz.
- Bakım’daki “Başlangıç Diskini Doğrula” mühürlü sistem anlık görüntüsünü değil, dosyalarının bulunduğu birimi denetler.
- Bir modülün kapatılmadan önce işini bitirmesi gerektiğini söyleyen not, o iş bitince kaybolur.
- Gece modu, Mac ya da ekran uykudan uyanınca harici ekranlarda sıcak renkleri ve yazılımla karartmayı yeniden uygular.
- Menü çubuğu, Genel Bakış ve Ağ sayfaları ondalıkları ve yüzdeleri her yerde bölgenizin biçiminde yazar, "1.8 MB/s" ile "54,77 GB" artık bir arada görünmez.
- Menü Çubuğu Düzenleyici, uygulamalar kapanınca denetimlerini kullanılabilir tutar ve taşıdığın simgenin altında menü çubuğunu artık yeniden dizmez.
- macOS gizli bir simgeyi göstermeyi reddettiğinde Menü Çubuğu Düzenleyici, işe yaramayacak bir liste yenilemesi önermek yerine bunu söyler.
- Menü Çubuğu Düzenleyici, aynı adlı iki simgesi olan bir uygulamada doğru simgeyi taşır ve başarılı bir taşımayı başarısız diye bildirmez.
- Menü Çubuğu Düzenleyici, geç yanıt veren uygulamanın simgelerini listede tutar ve yanıt vermeyenleri adıyla söyler; takılan uygulama listeyi bekletmez.
- Pano Geçmişi kapalıyken Genel Bakış’ın son satırında boşluk kalmaz: son kutu boş sütunlara yayılır.
- Sayfalar tek seferde tek eylemi öne çıkarır; başlık düğmeleri Yeniden Tara ve Yeniden Dene gibi tek biçim ve tek yazımı kullanır.
- Sekme çubukları sekme değiştirince yerinde kalır; sekmelerinin alt başlıkları farklı uzunlukta olan Ağ gibi sayfalarda da.
- Port Yöneticisi, Trafik, Güç Merkezi ve durdurma mesajları süreç kimliklerini Görev Yöneticisi'ndeki gibi düz sayı olarak gösterir (99.300 değil, 99300).
- Güç Merkezi’nin zamanlanmış olayları, sistem zamanlayıcıları ve geçmiş olaylar olmadan Güç Zamanlaması’ndaki programı gösterir; Düzenle onu açar.
- Disk Temizleyici, SwiftUI önizleme aygıtlarını simctl’in sildiği kadar ölçer; yanlış adlı Kestirmeler veri klasörünü incelenecek satır olarak gösterir.
- Görev Yöneticisi süreç belleğini Bellek kartıyla aynı ölçüyle, ayak iziyle gösterir; sıkıştırılan ve diske atılan sayfaları da sayar.
- Görev Yöneticisi'nin Sistem kapsamı root'a ve diğer hesaplara ait süreçleri listeler; hep Çalışıyor diyen durumun yerini Tür sütunu alır.
- Birden çok ekranda, çıkmak için basılı tut mesajı her zaman ana ekranda değil, imlecin olduğu ekranda görünüyor.
- macOS ekran kaydını durdurduğunda (Paylaşımı Durdur, ekranın çıkarılması) ya da dosya bitti demediğinde kayıt artık “kaydediliyor” durumunda kalmıyor.
- Ekran görüntüsü geçmişindeki kutular işlemlerini yalnız üzerine gelince değil, sağ tık menüsünde ve VoiceOver’da da sunuyor.
- Kenar çubuğu ve Komut Çubuğu araması görev yöneticisi dahil Sistem İzleme sekmelerini bulur; kenar çubuğu Güç Merkezi’ni de pil gibi sözcüklerle bulur.
- “Güvenli Sistem Verisini Temizle” kestirmesi kaldırdıklarını Geçmiş’e yazar, kaldıramadıklarını adlandırır ve Çöp’e taşınanı boşalmış saymaz.
- “Güvenli Sistem Verisini Temizle” kestirmesi tarama bitemediğinde hiçbir şey silmez.
- Güç Merkezi uyku engellerini başlıkta ve Uyku Engelleri’nde aynı şekilde süreç olarak sayar.
- Sistem İzleme'deki bölünen sahne sayısı, son birkaç dakikadaki örneklere göre değil, grafiğin gösterdiği bir dakikadaki artışı gösterir.
- SSH Yöneticisi yapılandırmadaki tek tırnakları ve ters eğik çizgi kaçışlarını ssh gibi okur; tırnaklı alias’lar ve boşluk ya da # içeren yollar doğru görünür.
- SSH Yöneticisi kesme işareti veya tırnak içeren bir değeri kaydederken tırnağa alır; ssh dosyayı artık geçersiz tırnak hatasıyla reddetmez.
- SSH Yöneticisi IdentityFile içindeki ${HOME} değerini çözer; artık anahtar bulunamadı uyarısı vermez.
- SSH sunucu düzenleyicisinden bir anahtarın izinlerini düzeltmek uyarısını hemen kaldırır ve salt okunur anahtarı salt okunur bırakır.
- SSH izin denetimi ssh’in kendi kurallarına uyar: bağlantılı config’in hedefini ve Include’ları denetler, okunabilir ya da root’a ait config’i işaretlemez.
- SSH bağlantı testi RemoteCommand’lı sunucuları başarısız göstermez, açık oturumun port yönlendirmeleriyle çakışmaz ve sunucunun LocalCommand’ını çalıştırmaz.
- Sağlık değerlendirmesi takas için yalnızca Mac gerçekten takas yaparken uyarır, ağır bir derlemenin geride bıraktığı takas yüzünden günlerce uyarmaz.
- VoiceOver her sekme çubuğunu her birine Modüller demek yerine neyi değiştirdiğiyle, örneğin Görünüm ya da Filtre diye adlandırır.
- Geçici dosya temizliği, uygulama ne kadar süredir açık olursa olsun çalışan bir uygulamanın soketini tutan klasörleri bırakıyor.
- Uygulama kaldırılırken bazı dosyalar silinemezse mesaj her dosyanın adını nedeniyle birlikte gösterir.
- USB ve Thunderbolt, her portta aynı hızda çalışan USB 2 bellekler ve kart okuyucular için artık yavaş kablo uyarısı göstermez.
- Ses Mikseri, yoğun bir anın ardından uygulamanın sesini dakikalarca geride bırakmak yerine görüntüyle aynı anda tutar.
- Ses Mikseri, sesi bir sistem yardımcısı üzerinden çalan Safari ve diğer uygulamaları listeler; böylece ses düzeyleri değiştirilebilir.
- Yenilikler, diğer alanlarda olduğu gibi Geliştirici, Hava Durumu, Yapay Zekâ Kullanımı, Disk Röntgeni ve Kaldırma notlarında da Aç düğmesi gösterir.
- Pencere Geçişi, MacPocket kısa süre meşgul kaldıktan sonra ⌘Tab’ı kendiliğinden geri alır, ⌘Tab’ı macOS’a bırakmak zorunda kalınca da bunu söyler.
- Kablosuna takılı Magic Keyboard, Trackpad ya da Mouse verdiğin adı korur ve pili dolunca şarj simgesini artık göstermez.
- Ses Mikseri’nin Yenile düğmesi sayfa açıkken artık yanıp sönmez.

### Removed
- Sistem İzleme’nin bellek kartında artık Önbelleği Boşalt yok; bellek baskısında neyin işe yaradığını söyler, Bakım’daki Belleği Boşalt yerinde duruyor.

## 1.5.5 — December 18, 2026

### Features
- Başlangıç diski dolunca Genel Bakış, büyük geliştirici önbelleklerini harici diske taşımayı önerir ve Depolama Yeri’ni açar.
- Menü çubuğunun güç paneli ve Genel Bakış fanlar elle ayarlıyken bunu söyler; panel fanları tek tıkla sisteme bırakabilir.
- İstatistik Çubuğu öğesinin sağ tık menüsü izlemeyi duraklatır ya da sürdürür ve o öğenin seçeneklerini İstatistik Çubuğu sayfasında açar.
- Geliştirici’de Konteynerler sekmesi var: Docker, OrbStack ve Colima konteynerleri compose projesine göre; portlar, CPU, bellek, başlat, durdur ve günlükler.
- Araçlar’a eklenen Güvenlik Durumu, FileVault’u, güvenlik duvarını, güncellemeleri, uzaktan erişimi ve Time Machine yedeğini ne yapılacağıyla gösterir.
- Komut Çubuğu, pano öğesini ⌥↩ ile düz metin olarak yapıştırır, uygulamayı ⌘↩ ile Finder’da gösterir ve listedeki sonucu ⌘1–⌘9 ile çalıştırır.

### Improved
- Pratik Araçlar’ın JSON biçimlendiricisi JSON’un hangi satır ve sütunda geçersiz olduğunu söyler.
- Port Yöneticisi, Docker ya da OrbStack’in tuttuğu bir portun arkasındaki konteyneri ve compose projesini gösterir; Durdur yalnız o konteyneri durdurur.
- Kapatma Koruması açıkken yazmak hızlı kalır: tuş basışları MacPocket meşgulken onu beklemez.
- Depolama Yeri uzun bir taşımada ne kadarının kopyalandığını gösterir ve taşımayı durdurabilir; yarım kopyayı siler, ayarı değiştirmez.
- Elle ayarlanan fan hızları, MacPocket penceresi kapalıyken arka planda çalışırken de kesintisiz korunur.
- Güç Merkezi, “Ekranı da açık tut” ekranın boşta kapanmasını engellediğinde uyarır ve bunu kapatan bir düğme sunar.
- İzleme duraklatıldığında canlı değer gösteren menü çubuğu öğeleri soluk görünür; donmuş sayılar artık güncelmiş gibi durmaz.
- İşaretli uygulamaları kaldırma durdurulabilir; henüz sıra gelmeyen uygulamalar kurulu ve işaretli kalır.
- Pano Geçmişi kopyalanan görselleri arka planda hazırlar; büyük bir ekran görüntüsünü kopyalamak MacPocket’i artık takıltmaz.
- Pano Geçmişi’nin listesi ve paneli, geçmişte bütün günlük dosyaları gibi çok uzun kopyalanmış metinler olduğunda da akıcı kalır.
- Dock Önizlemeleri imleç hareket ederken daha az işlemci kullanır: Dock’un konumu artık her fare hareketinde okunmaz.
- Güç Merkezi fan hızlarını yalnızca bir kez, fan kartında gösterir ve yardımcıya yalnızca elle fan profili açıkken sorar.
- MacPocket meşgulken kaydırma ve fare tuşları akıcı kalır: fare tuşu ve tekerlek ayarları artık onu beklemez.
- Güç Merkezi’nin Geçmiş bölümü Mac’in güç günlüğünü birkaç kat daha hızlı okur.

### Changed
- Pano Geçmişi kullandığı belleği de sınırlar: 64 MB metni ya da diske kaydedilmiyorsa 256 MB görseli aşınca en eski sabitlenmemiş öğeler silinir.
- Kenar çubuğu ve menü çubuğu panelindeki güncelleme bildirimi artık uyanık tutmayla ilgili not göstermiyor.

### Fixed
- Sağ tık menüsündeki çıkış komutu İngilizcede “Quit MacPocket” yazar ve Türkçede paneldekiyle aynı ifadeyi kullanır.
- AI Kullanımı, kullanım yanıtında okuyamadığı tek bir kayıt olduğunda Claude hesabının limitlerini göstermeyi sürdürür ve aynı adlı iki limiti ayrı listeler.
- AI Kullanımı, Antigravity’nin beş saatlik ve haftalık limitleri için hız tahminini gösterir ve beş saatlik limitlerini diğer oturum limitleri gibi renklendirir.
- AI Kullanımı, henüz tanımadığı bir limiti her birine “Diğer limit” demek yerine sağlayıcının kendi adıyla gösterir.
- AI Kullanımı ayarları, MacPocket’ın bildirimleri kapalıysa bunu Sistem Ayarları düğmesiyle birlikte söyler; kota uyarıları sessizce durmaz.
- AI Kullanımı, bir limit sıfırlanınca kotayı hemen yeniden okur ve süresi biten pencerenin değerini alarm rengiyle göstermez.
- AI Kullanımı, uykudan uyanma gibi bir ağ hatasından sonra tüm yenileme aralığını beklemeden bir dakika içinde yeniden dener.
- AI Kullanımı, okuma sürerken hesaplar veya ayarlar değişince bir hesabı tüm aralık boyunca okunmamış bırakmaz.
- AI Kullanımı, her hesabın kotasını en yavaş hesabı beklemeden geldiği anda gösterir.
- AI Kullanımı, istek sınırına takılan hesabın ne zaman yeniden deneneceğini, Yenile düğmesinin ipucu da sonraki isteğin ne zaman gideceğini söyler.
- Uygulama Dondurucu, MacPocket çöktüğünde ya da zorla kapatıldığında dondurduğu uygulamaları bir sonraki açılışı beklemeden hemen sürdürür.
- Performans, harici disk takılı değilken başlangıç diskini disk seçimine eklemez; disk geri takılınca puanlanan yine o disk olur.
- Performans geçmişi, okunamayınca bir sonraki ziyarette yeniden okunur, neyin başarısız olduğunu söyler ve okunamayan dosyanın nereye taşındığını gösterir.
- İstatistik Çubuğu’nun Bluetooth modülü, bir Logitech aygıtı tek bir yanıtı kaçırınca onu beş dakika bilinmiyor göstermek yerine son düzeyini korur.
- İstatistik Çubuğu’nun Bluetooth modülü, aynı modelden iki Logitech aygıtını kendi düzeyleriyle gösterir.
- İstatistik Çubuğu’nun Bluetooth modülü, bir Logitech aygıtı okuma sırasında yanıt vermeyi bırakınca uygulama yeniden açılana dek güncellenmeyi bırakmaz.
- Arka planda bir yenileme sürerken Bluetooth listesini açınca, yenileme bitince AirPods ve diğer aksesuarlar yine de yeniden okunur.
- İstatistik Çubuğu’nun Bluetooth modülü, AirPods ve diğer aksesuarların düzeylerini Fransızca veya Almancadaki “85 %” gibi her dilin yüzde biçiminde okur.
- Pano Geçmişi’nin zamanlı temizliği, çok büyük bir metin veya görsel gibi geçmişin tutmadığı daha yeni bir kopyayı artık silmez.
- Pano Geçmişi, macOS panoyu okumayı engellediğinde veya her okumada izin sorduğunda sessizce kaydı bırakmak yerine bunu söyler ve ayara götürür.
- Pano Geçmişi, kopyayı yapan uygulama bunu bildirdiğinde kopyayı ona yazar; menü çubuğundaki bir parola yöneticisini hariç tutmak artık işe yarar.
- Pano Geçmişi KeePassXC, Proton Pass, NordPass ve LastPass kopyalarını kaydetmez; hariç tutma listesini önceden kaydedenlerde de.
- Pano Geçmişi, TextExpander, TypeIt4Me ve Typinator gibi metin genişleticilerin kısa süreli kopyalarını artık tutmaz.
- Kapatma Koruması, MacPocket meşgulken ⌘Q basılı tutma bitmeden bırakıldığında uygulamayı artık kapatmaz.
- Komut Çubuğu, uygulama listesi yeniden okunurken de açılır açılmaz uygulamalarını listeler, böylece hızlı bir arama onları bulur.
- Komut Çubuğu, bir pano öğesini öne gelmesi biraz süren uygulamaya da yapıştırır, yapıştıramadığında da nedenini söyler.
- Depolama Yeri geri almadan sonra bir önbelleği yeniden taşır; diskte kalan klasör için "klasör boş değil" hatası yerine Çöp'e taşımayı önerir.
- Depolama Yeri, sayfa değiştirince de süren taşımayı, geri almayı ya da silmeyi göstermeye devam eder ve döndüğünde sonucunu gösterir.
- Depolama Yeri, ayarı diski izleyemeyen aracı gösterir ve taşınan araçların kaydı okunamadığında uyarır.
- Depolama Yeri'nin geri alması, arşivleri ya da modelleri geri kopyalamadan önce başlangıç diskindeki boş alanı denetler; diski doldurmaz.
- Disk Temizleyici, DerivedData’yı, Swift önbelleklerini ve Bun ile Deno önbelleklerini onları kullanan bir derleme ya da kurulum sürerken korur.
- Disk Temizleyici, Android Studio açıkken Android Studio önbelleklerini korur.
- Disk Temizleyici, Çöp’e Taşı kipinde Docker temizliği gibi komut satırlarını kalıcı silinecek diye işaretler; Return artık onları onaylamaz.
- Disk Temizleyici, çalışan komut satırlarını artık Çöp’e taşındı diye bildirmez.
- Dock Önizlemeleri, bir uygulama kapanmayı ya da gizlenmeyi reddettiğinde işe yaramış gibi kapanmak yerine bunu söyler.
- Mac elle fan hızı için fazla ısındığında fanlar soğuyana dek sisteme döner, ardından seçtiğin fan profili yeniden uygulanır.
- Elle seçilen fan profili, Güç Merkezi açılana ya da bir ağ taraması çalışana dek beklemeden MacPocket açılır açılmaz yeniden uygulanır.
- Görev Yöneticisi, unutulan süreç uyarıları duraklatıldığında bunu Sürdür düğmesiyle gösterir; süre dolunca duraklatma kendiliğinden kalkar.
- Unutulan süreçler, otomatik durdurma bir duraklatma, yük düşüşü ya da kural değişikliğiyle iptal edilince “durdurulacak” bildirimini geri alır.
- Gizli Ayarlar, Finder’ı yeniden başlatmanın pencerelerini kapattığını ve süren kopyalamaları kesebileceğini Uygula’dan önce söyler.
- Homebrew Keşfet, bölümler arasında hızlı geçtiğinde ya da aynı aramada Return'e bastığında paket açıklamalarını korur.
- Homebrew paket ayrıntıları son sürümü revizyonuyla gösterir; güncel bir paket artık son sürümden eskiymiş gibi görünmez.
- Homebrew’un Yenile düğmesi Yapılandırma’yı ve indirme önbelleği boyutunu yeniden okur, çakışan okumalarda en yeni listeleri tutar.
- Homebrew, bir güncelleme ya da başka bir değişiklik bitmeden önce başlatılan temizlik önizlemesini veya doctor raporunu artık göstermez.
- Hosts Dosyası, başka bir Ağ sekmesine ya da sayfaya geçip döndüğünde kaydedilmemiş değişiklikleri korur.
- Hosts Dosyası, sayfa açıldıktan sonra başka bir uygulamanın eklediği satırları artık silmez; yüklemek mi üzerine kaydetmek mi istediğini sorar.
- Uyanık Tut otomasyonu, sen çalışırken oturumu kilitli saymak yerine koşullar sağlandığında başlar.
- Yerel Ağ’ın yeni cihaz bildirimleri, Mac’in ilk kez katıldığı bir ağdaki (ofis, kafe) tüm cihazları artık listelemez.
- Yerel Ağ, 30 gündür görülmeyen adsız cihazları unutur; değişen özel Wi-Fi adresleri artık birikmez.
- Uygulama artıkları, Mail ve Bul gibi paylaşılan macOS ayarlarını ya da adı bir uygulamanın bundle kimliği olmayan dosyaları artık silmeyi önermez.
- İngilizce arayüzde İstatistik Çubuğu önizlemesi ve simülatör görünüm menüsü “On” yerine “Light” seçeneğini gösterir.
- İzleme duraklatıldığında menü çubuğu panelindeki süreç listeleri sonsuza dek ölçmek yerine bunu söyler ve Sürdür düğmesini gösterir.
- Saat panelindeki dünya saati, tarihi bu Mac’inkinden farklıysa yalnızca 24 saat fark olduğunda değil her zaman Yarın ya da Dün yazar.
- Menü Çubuğu Düzenleyici’de taşımayı iptal etmek ya da macOS’un yarıda kestiği bir taşıma simgeyi yarı yolda bırakmak yerine eski yerine koyar.
- Menü Çubuğu Düzenleyici, menü çubuğu simgesi olmayan gizli gruptaki uygulamaları artık listelemez ve saymaz.
- Kesinti bildirimleri artık yalnız bağlantı koptuğunda değil, Wi-Fi bağlıyken internet gittiğinde de fark eder.
- Mac’i uyutup uyandırmak artık kesinti kaydetmez ve bağlantı bildirimi göndermez.
- Port Yöneticisi, UDP gösterilirken mDNS ve QUIC’in geçici istemci portlarını artık ağa açık hizmet olarak listelemez.
- Port Yöneticisi, otomatik yenileme sırasında “UDP’yi de göster” açıldığında eski listeyi tutmak yerine UDP portlarını listeler.
- Güç Merkezi’nin uyku geçmişi, pili olmayan Mac’lerde her satırda %0 şarj göstermez.
- Güç Merkezi’nin 24 saatlik uyku ve uyanma sayıları, geçmiş listesinde hangi filtre seçili olursa olsun aynı kalır.
- Güç Zamanlaması, tek seferlik bir olay gerçekleşince onu listeden kaldırır; göreli zamanlar da güncel kalır.
- Görev Yöneticisi, Xcode’un git aracı gibi bir uygulamanın içindeki araçları o uygulama çalışmıyorken artık tek satırda toplamaz.
- Görev Yöneticisi’nde en çok CPU ve bellek kullanan süreç düğmeleri, liste başka bir sütuna göre sıralıyken de süreci seçer ve ona kaydırır.
- Görev Yöneticisi’ndeki Sonlandır uygulamadan çıkmasını ister, böylece açık belgeleri kaydetmeyi önerebilir; Zorla Sonlandır ayrı bir seçenek olarak kalır.
- Port Yöneticisi’nde durdurulan bir sürecin mesajı artık Görev Yöneticisi’nde veya menü çubuğunda kalmaz; tersi de geçerlidir.
- Bir süreci durdurmak, çıkmasını beklerken CPU ve bellek grafiklerine artık fazladan nokta eklemez.
- Hızlı İşlemler, büyük bir Çöp boşaltılırken işlemin durdurulduğunu söylemek yerine Finder’ın boşaltmaya devam ettiğini söyler.
- Ekrandan Al, yalnız Türkçe ve İngilizceyi değil, Almanca veya Fransızca aksanlar gibi diğer dillerindeki metni de okur.
- Tüm Ayarları Sıfırla artık kurulum yardımcısını yeniden açmaz ve geçmişleri silmez; içe aktarılan ayar dosyası da başka bir Mac’in geçmişlerini getirmez.
- Alan Haritası, içindeki dosyalar taramadan sonra değişen bir klasörü korur; onaylanan boyutta hiç görünmeyen çalışmaları silmez.
- Alan Haritası, Çöp’teki bir kopyayı yinelenen olarak sunmaz ve varsayılan olarak önbellek klasörleri dışındaki kopyayı tutar.
- Alan Haritası, tutulan kopya taramadan sonra düzenlendiyse, taşındıysa ya da silindiyse dosyanın diğer kopyalarını korur.
- Alan Haritası, kaldıramadığı öğelerin sayısını söyler ve her birini nedeniyle adlandırır; en çok üç çıplak nedeni tekrarlamaz.
- Alan Haritası, kimlik istemi açıkken seçim değiştiyse hiçbir şeyin silinmediğini söyler.
- Hız Testi, sıralı, yalnız indirme ve yalnız yükleme ölçümlerinde “—” yerine yanıt verme değerini gösterir.
- SSH Yöneticisi yeni bir hostu, ona da uyan Host * !bastion veya Host *.internal gibi joker blokların üstüne ekler; böylece ayarları geçerli olur.
- SSH Yöneticisi, daha önce gelen bir joker blok ya da dosyanın başı bir hostun ayarını geçersiz kıldığında uyarır; ssh ilk bulduğu değeri kullanır.
- Stres testi, izleme duraklatılmışken donmuş sıcaklık, fan ve güç değerlerini canlıymış gibi kaydetmez.
- Sistem Verisi widget’ı tarama ya da temizlikten hemen sonra güncellenir, küçük boyutu ölçüm zamanını gösterir ve boş hâli Disk Temizleyici’yi işaret eder.
- Oturumu kapatma, yeniden başlatma ve kapatma MacPocket yüzünden beklemez: performans testi ya da kayıt durur, diğer işlemlere 10 saniye verilir.
- Performans testi sırasında “Durdur ve Çık”, oturum kapatmayı, yeniden başlatmayı ya da kapatmayı iptal etmeden MacPocket’ten çıkar.
- Ağ Trafiği, bir uygulamanın bağlantılarından biri kapandığında hızını ve toplamını korur; artık “—” göstermez ve toplamı sıfırdan başlatmaz.
- Ağ Trafiği, bu Mac’teki programların kendi aralarındaki (localhost) trafiği, örneğin bir düzenleyicinin dil sunucusunu, artık indirme ve yükleme saymaz.
- Uygulama kaldırma, yalnız bir kısmını silebildiği klasör için taramadan sonra değişti demek yerine yönetici parolası ister.
- Tamamen Kaldır, seçili öğeleri kaldırırken “Bir daha sorma” seçilmiş olsa bile her zaman önce sorar.
- Tamamen kaldırma, /Library’deki arka plan hizmetleri silinemezse uygulamayı bırakır; hizmetler uygulama olmadan sürekli hata vermez.
- Başarısız bir uygulama kaldırma artık öğelerin Çöp’e taşındığını söyleyen yeşil bir sonuç kartı göstermez.
- Uygulamayı tamamen kaldırmak, Homebrew komutunun önbelleği gibi yalnız adıyla eşleşen klasörleri bırakır ve kontrol etmen için işaretler.
- Bir uygulamanın iki kopyasından birini kaldırmak, diğer kopyanın kullandığı ayar ve verileri bırakır ve o kopyayı gösterir.
- Open-Meteo ve Tomorrow.io’dan gelen hava durumu, diğer kaynaklar gibi deniz seviyesi basıncını gösterir; kaynak değişince değer artık sıçramaz.
- Open-Meteo’dan gelen hava durumu yerin kendi saat dilimini kullanır; kayıtlı yerin saat dilimi yanlış olsa bile saatler ve günler doğru çıkar.
- Hava Durumu yenilenemeyen tahmini soluk gösterir ve ne zaman güncellendiğini yazar; altı saat sonra menü çubuğu hava simgesini kaldırır.
- Wi-Fi’ın kanal önerisi 40, 80 veya 160 MHz ağlarda kanal bloklarını bütün olarak karşılaştırır; artık aynı yoğun blok içindeki bir kanalı önermez.
- Pencere Yerleşimi, en küçük boyutu olan bir pencereyi bir kısmını ekranın dışına itmek yerine gönderildiği kenara dayalı olarak ekranda tutar.
- Pencere Yerleşimi, VoiceOver ya da başka bir yardımcı uygulama açıkken de pencereleri doğru boyut ve konuma yerleştirir.
- Pencere Geçişi, Dock Önizlemeleri ve Komut Çubuğu, dondurulmuş bir uygulamayı penceresini öne getirmeden önce sürdürür; ona geçmek hızlı olur.

## 1.5.4 — December 18, 2026

### Features
- Homebrew’un Keşfet bölümü, son 30, 90 veya 365 günde en çok kurulan paketleri listeler.
- Bir güncelleme olduğunda Ayarlar ve güncelleme uyarısı, o sürümün değişikliklerine web sitesinde bağlantı verir.

### Improved
- Homebrew’un Güncellemeler bölümünde Güncellemeleri Denetle var; paket listelerini yeniler, yeni sürümler Genel Bakış’a gitmeden görünür.
- Hava Durumu, başarısız bir güncellemeden birkaç dakika sonra, bir saat beklemek yerine yeniden dener.

### Changed
- Yardım › MacPocket Yardımı, GitHub’daki README yerine MacPocket web sitesini uygulamanın dilinde açar.
- Yenilikler her değişikliği, başında alanının adı olmadan, Özellikler, İyileştirilen, Değişen ya da Düzeltilen altında kendi satırında yazar.

### Fixed
- Git menüsü Performans ve Geliştirici sayfalarını da listeler.
- Homebrew’un Keşfet bölümü, Güncellemeleri Denetle’den, yeni bir tap’ten ya da zamanlanmış otomatik güncellemeden sonra yeni eklenen paketleri bulur.
- Homebrew’un Doctor raporu, bir onarımdan veya başka bir değişiklikten sonra aynı düzeltmeyi yeniden önermek yerine temizlenir.
- Homebrew’un Güncellemeler listesi, hiçbir şeyi yükseltmeyen zamanlanmış bir güncellemeden sonra yenilenir.

### Removed
- Ayarlar › İzleme, Görev Yöneticisi’nin Kullanıcı ve İş Parçacığı sütunlarını artık listelemez; bunlar Görev Yöneticisi’nin Sütunlar menüsünde yer alır.
- Ayarlar › Görünüm, Liquid Glass notunu ikinci bir Materyaller bölümünde tekrarlamaz.

### Security
- Homebrew’un popüler listesi, Hava Durumu ve genel IP sorgusu, indirme boyut sınırını aştığı anda indirmeyi keser.
- Hava Durumu istekleri 30 saniye sonra vazgeçer ve kimlik bilgisi ya da çerez saklamaz.

## 1.5.3 — December 17, 2026

### Features
- **Geliştirici:** Homebrew’un Keşfet bölümü son 30 günde en çok kurulan paketleri listeler, kurulu ve eski olanları işaretler, kurar ya da günceller.

### Improved
- **Geliştirici:** Homebrew sekmesi sayfanın tüm genişliğini kullanır, aramayı araç çubuğu yerine sayfada tutar ve en son kullandığın bölümle açılır.
- **Yenilikler:** Değişiklikler alana göre gruplanır; her alanın adı bir kez yazılır, değişiklikleri altında ayrı satırlarda durur.

### Changed
- **Güncellemeler:** Güncelle en yeni sürümü tek tıkla indirip kurar ve yeniden açar; arka planda önceden bir şey hazırlanmaz.

### Fixed
- **Güncellemeler:** Güncellemeleri Denetle, daha önce bulunup kurulmamış bir sürüm olsa da her zaman en yeni sürümü bulur.
- **Yenilikler:** Pencere, yalnız düzeltme içeren bir sürüme yeniden başlatıldığında da açılır.

## 1.5.2 — December 17, 2026

### Features
- **Hava Durumu:** Menü çubuğu öğesi sıcaklığın ardından şehri de gösterebilir, örneğin “18° İzmir”.
- **Hava Durumu:** Renkli hava simgesi seçeneği güneşi sarı, yağmuru mavi, karı camgöbeği çizer; açık ve koyu menü çubuğunda okunur.

### Fixed
- **AI Kullanımı:** Klasörü kaybolan bir Claude profili seni girişe yönlendirmek yerine “Profil klasörü bulunamadı” der.
- **AI Kullanımı:** Bu hesabın kartı “Takibi Kaldır” seçeneğini sunar; klasör bağlı olmayan bir diskte olabileceği için hiçbir şey kendiliğinden kaldırılmaz.
- **Hava Durumu:** Menü çubuğu öğesi metni kadar geniştir; sıcaklığın yanında boşluk kalmaz.
- **Hava Durumu:** Yerler bildiğin adla görünür, örneğin “Izmir İzmir Türkiye” yerine “İzmir”.

## 1.5.1 — December 16, 2026

### Features
- **Geliştirici:** Homebrew sekmesi paket arayıp kurar, ayarları ve depoları satırı göstererek değiştirir, seçtiğin paketleri belirlenen sıklıkta günceller.

### Improved
- **Geliştirici:** Homebrew genel bakışı güncellemeleri, Doctor’ı, açılabilecek alanı ve servisleri tek bakışta gösterir, bağımsız formülleri listeler, Brewfile verir.
- **Geliştirici:** Homebrew paketleri ve servisleri tablolarda listeler, Doctor’ın onarımlarını yerinde yapar ve her adımın sonucunu söyler; brew çıktısı Ayrıntılar’da.
- **İstatistik Çubuğu:** Simgeler her görünümde macOS’un kendi menü çubuğu öğeleriyle aynı boyut ve kalınlıktadır; Uyanık tut fincanı gibi geniş simgeler küçük kalmaz.

### Changed
- **Geliştirici:** Homebrew kendini güncelleyen cask’leri her zaman listeler, sürümü olmayan cask’leri dışarıda bırakır ve denetimini Doctor olarak adlandırır.
- **Geliştirici:** Yönetici parolası isteyen Homebrew adımları seni Terminal’e göndermek yerine parolayı MacPocket’te sorar.
- **İstatistik Çubuğu:** Mini grafik, dikey çubuk, yatay çubuk, pasta, halka ya da çekirdek görünümündeki öğe grafiğini simge olarak kullanır, yanına modül simgesini çizmez.

### Fixed
- **Geliştirici:** Üçüncü taraf depodan gelen cask’ler Homebrew’un kurulu listesinde güncellemelerini gösterir.
- **Geliştirici:** Homebrew’un son güncelleme zamanı Homebrew 7 ile yeniden görünür.
- **Geliştirici:** Homebrew’daki Tümünü Güncelle yalnız listelediği paketleri günceller.
- **Geliştirici:** Homebrew’un cask listesi bir formül filtresi seçildikten sonra artık boş görünmüyor.
- **Geliştirici:** Homebrew, hiç formül ya da cask kurulu değilse aramayı değiştirmeni istemek yerine bunu söyler.
- **Geliştirici:** VoiceOver bir Homebrew güncellemesinin formül mü cask mi olduğunu söyler.
- **Araçlar:** Bir aracı yıldızlamak artık modülü kapalı araçların favorilerini silmiyor.
- **Ağ:** Bağlantı yokken kapatılıp sonra yeniden açılan Ağ Yönetimi modülü, aradaki süreyi artık kesinti olarak kaydetmiyor.
- **Ses Çıkışı:** Sessizdeyken çıkarılıp geri takılmayan bir mikrofon varken başka bir mikrofonun sesi açılınca artık “henüz eski haline dönmedi” denmiyor.
- **Metin Kısayolları:** Metin kısayollarını açıp kapatan Kestirmeler eylemi, modül kapalıyken içe aktarılan ya da sıfırlanan hariç uygulamaları artık geri almıyor.
- **Fare:** Çift tıklama süzgeci tıklamaların arasını tıklamanın kendi zaman damgasıyla değil sistem saatiyle ölçer; seçilen süre her Mac’te aynı kalır.
- **İstatistik Çubuğu:** Değer simgesinin hemen yanında durur; hava durumu öğesinde sıcaklığın önünde geniş boşluk kalmaz.
- **İstatistik Çubuğu:** Uyanık tut kapalıyken her görünümde fincanını ortalanmış gösterir; boş alan, boş halka ya da boş çubuk kalmaz.

## 1.5.0 — December 16, 2026

### Features
- **AI Kullanımı:** Her limit ve hesap menü çubuğundan, panellerden veya ikisinden birden gizlenebilir; menü çubuğu değeri seçilen bir limiti gösterebilir.
- **Ses Çıkışı:** Bir kısayol, bir düğme ve bir Kestirmeler eylemi mikrofonu sessize alır; sessizdeyken menü çubuğunda isteğe bağlı bir simge görünür.
- **Ses Çıkışı:** Oynat tuşu, kulaklık ya da bir Bluetooth aygıtı Apple Music’i kendiliğinden açtığında Apple Music hemen kapatılabilir.
- **Kapatma Koruması:** Seçtiğin uygulamalar son pencereleri kapanınca kapanabilir.
- **Geliştirici:** Yeni Homebrew sekmesi paketleri günceller, sabitler ve kaldırır, servisleri yönetir, temizliği önizler; aynı anda tek işlem çalışır, çıktısı canlı görünür.
- **Sistem gereksinimleri:** MacPocket macOS 27’nin yanı sıra macOS 26 Tahoe’da da çalışır.
- **Modüller:** Kapalı bir modül uygulamanın her yerinden kalkar ve yüklenmez; Ayarlar › Modüller’de kategoriler, hazır ayarlar ve tek adımda geri alma var.
- **Fare:** Trackpad ve fare için kaydırma yönü ayrı ayrı doğal ya da standart seçilir, Trackpad sayfasından da; Magic Mouse fare sayılır.
- **Fare:** İsteğe bağlı çift tıklama süzgeci, yıpranmış bir tuşun tıklamanın hemen ardından gönderdiği fazladan tıklamayı yok sayar.
- **İstatistik Çubuğu:** Her öğe simgesini, etiketini ve değerini istediğin gibi birlikte ya da tek başına gösterir; aranabilir listeden kendi simgesini ve kısa etiketini alır.
- **İstatistik Çubuğu:** Bir öğe yalnız ağ ya da disk meşgulken veya yalnız değeri uyarı eşiğini geçmişken görünebilir.
- **Metin Kısayolları:** Yeni araç, herhangi bir uygulamada yazdığın kısa bir tetikleyiciyi tarih, saat, pano ve imleç yer tutucularıyla tam metne çevirir.

### Improved
- **İstatistik Çubuğu:** Öğeler simgeyi değerin sonuna koyabilir, dar rakamlarla sıkı boşluk kullanabilir, ağ hızını bit olarak gösterebilir; bir öğenin görünümü hepsine uygulanır.
- **Ses Mikseri:** Uygulamalar kısa sesler çalarken mikser iki dakikada 815 ms yerine 5 ms işlemci zamanı kullanır.
- **Güç Merkezi:** Her dakikanın pil ölçümü kaydedilirken iki haftalık geçmişin tamamı, 3,5 MB’a kadar, artık her dakika kopyalanmıyor.
- **Yerel Ağ:** Sayfayı açtığında bellek kullanımı 141 MB yerine en fazla 99 MB’a çıkar; uygulama sonrasında 10 MB daha az bellek tutar.

### Changed
- **Fare:** “Dikey kaydırmayı ters çevir” artık farenin kaydırma yönü; ters çevrilmiş tekerlek eskisi gibi kayar, Magic Mouse da artık ters kayar.

### Fixed
- **Arayüz:** “Açılışta ana pencereyi göster” kapalıyken, pencere açıkken yeniden başlatma ya da çökme olduysa pencere artık açılmıyor.

## 1.4.4 — December 15, 2026

### Features
- **Ağ:** Genel Durum sekmesi açılınca bağlantıyı ölçer; Wi-Fi bağlantısını, adresleri, DNS sunucularını, anlık trafiği ve kesintileri gösterir.
- **Geliştirici:** Yeni Araç Zinciri sekmesi kurulu Xcode’ları, seçili araç zincirini ve Swift sürümünü gösterir, yeni bir kabuğun PATH’ini denetler.
- **Geliştirici:** Simülatörler Masaüstü’ne ekran görüntüsü ve ekran kaydı alır, açık ve koyu görünüm arasında geçer, sanal konum ayarlar.
- **Geliştirici:** Projeler her deponun commit e-postasını ve imzasını gösterir, kendi klasörlerini kabul eder, bir geliştirme sunucusunu kendi satırından durdurur.

### Improved
- **Geliştirici:** Depolama Yeri bir diskin yazma hızını her ziyarette değil, her açılışta bir kez ölçer.
- **Geliştirici:** Simülatörler’de Yenile ilerlemeyi gösterir; bir işlem yalnız değiştirdiği aygıtın uygulamalarını yeniden okur.
- **Erişilebilirlik:** AI Kullanımı ve Hava Durumu yazıları sistem metin stillerini kullanır; depolama, cihaz ve hızlı işlem renkleri açık ve koyu görünümde okunur kalır.
- **Araçlar:** Ağ Trafiği, Wi-Fi, Port Yöneticisi ve disk sağlığı ölçümleri pencere gizliyken durur; ayar ve izin denetimleri arka planda daha seyrek çalışır.
- **Performans:** Monitör parlaklığı ve sesi, pano görsel küçük resimleri ve saat açılır penceresi çalışırken uygulamayı bekletmez.

### Fixed
- **AI Kullanımı:** Menü çubuğu öğesi her hesabı kendi adıyla gösterir (“Claud” yerine “work”), koyu çubukta ve önizlemesinde okunaklı kalır.
- **Geliştirici:** Yarıda kesilen bir proje okuması artık projenin durumu olarak hatırlanmaz.
- **Geliştirici:** Projeler, git yoksa her depoyu okunamadı diye işaretlemek yerine bunu bir kez söyler.
- **Geliştirici:** Projeler sembolik bağlantı olan proje klasörünü arar; arama sınıra ulaştığında ya da bir klasörü okuyamadığında söyler.
- **Geliştirici:** Projeler araması Türkçede I ve İ içeren adları da bulur.
- **Geliştirici:** Depolama Yeri yalnız son yüklemesini gösterir; daha yavaş eski bir yükleme artık onun üstüne yazmaz.
- **Geliştirici:** Depolama Yeri, sayfa açıkken takılan diski gösterir.
- **Geliştirici:** Bir simülatör işleminin sonucu sen kapatana kadar listenin üstünde kalır; başarı mesajı kendiliğinden kaybolur.
- **Geliştirici:** Simülatörler ve Projeler; uygulama listesi, Simulator, bir düzenleyici ya da push içeriği başarısız olduğunda bir şey yapmamak yerine bunu söyler.
- **Dil:** “Geçen hafta” gibi zaman ifadeleri sistem dili yerine MacPocket’te seçilen dili kullanır.

## 1.4.3 — December 12, 2026

### Features
- **AI Kullanımı:** Giriş yapılmış Google Antigravity hesabı kurulum gerekmeden izlenir; her model grubunun 5 saatlik ve haftalık limitleri gösterilir.
- **AI Kullanımı:** Bu Mac’te giriş yapılmış her Claude profili ve Codex hesabı kurulumsuz izlenir; süresi dolan Claude oturumları arka planda yenilenir.
- **AI Kullanımı:** GLM (Z.ai) kodlama planı kotaları, Anahtar Zinciri’nde kalan bir API anahtarıyla izlenir.
- **AI Kullanımı:** Her limit sıfırlanmasına kalan süreyi ve mevcut hızın o zamana kadar yetip yetmediğini gösterir.
- **AI Kullanımı:** İsteğe bağlı bir bildirim, kritik seviyeye ulaşan bir limit sıfırlandığında haber verir.
- **İstatistik Çubuğu:** Güç açılır penceresi, dizüstü Mac’lerde pilin maksimum kapasitesini ve döngü sayısını gösterir.
- **İstatistik Çubuğu:** Ağ açılır penceresi Wi-Fi ağını, kanalı, bandı ve bağlantı hızını, istersen genel IP adresini de gösterir.
- **İstatistik Çubuğu:** Disk açılır penceresi, diskten en çok okuyan ve diske en çok yazan süreçleri listeler.
- **İstatistik Çubuğu:** İsteğe bağlı bir bildirim, bir sıcaklık sensörü Güç öğesinin kritik eşiğine ulaştığında uyarır.

### Improved
- **AI Kullanımı:** Panel her hesabı kendi kartında gösterir; yenilenemeyen bir oturum ne yapılacağını söyler.

### Changed
- **AI Kullanımı:** AI Kotaları’nın adı artık AI Kullanımı.

## 1.4.2 — December 10, 2026

### Features
- **Genel Bakış:** İşlemci kutusu grafiğin altında her çekirdek için bir çubuk gösterir: performans ve verimlilik çekirdekleri kendi renkleriyle, P ve E etiketleriyle.
- **Genel Bakış:** Sıcaklıkların tek yeri olan Güç ve Isı en sıcak sensörü ve son eğrisini öne çıkarır; ardından fan hızı, pil ve güç tüketimi gelir.
- **Genel Bakış:** Disk kutusu doluluğu, yer azaldıkça turuncuya, sonra kırmızıya dönen bir halkayla gösterir; altında anlık okuma ve yazma hızı yer alır.
- **Genel Bakış:** Yeni GPU ve Bağlantı kutuları GPU yükünü, ağ bağlantısını, internet erişimini, VPN’i ve Wi-Fi sinyalini gösterir.
- **Genel Bakış:** Hızlı Ayarlar istatistik çubuğu modüllerini onay kutularıyla açıp kapatır; gizli dosyalar ve pencere yerleşimi menüsünde kalır.

### Improved
- **Genel Bakış:** Bellek baskıyı ve takası adıyla söyler; Sistem üç yük ortalamasını ve Mac’in son açılışını gösterir.
- **Genel Bakış:** Her kutunun kendi rengi var; Ağ indirmeyi yeşil, yüklemeyi kırmızı olarak okuyla yan yana, oturum toplamlarının üstünde gösterir.
- **Genel Bakış:** Uyarı düzeyleri renklerinin yanında sözcükle de yazılır; her kutu sağ tıklamayla kendi sayfasını açar.
- **Liquid Glass:** Açılır pencerelerdeki ve cam panellerdeki arama alanları ile düğmeler düz dolgu kullanır; cam artık camın üstüne binmez.
- **Liquid Glass:** Yüzen paneller ve göstergelerdeki yazılar tam kontrastlı renkler kullanır, parlak arka planlarda da okunur kalır.
- **Liquid Glass:** Yüzen paneller ve göstergeler aynı köşe yarıçapını kullanır, ekran görüntüsü küçük resminin köşeleri kartına uyar.
- **Liquid Glass:** Şeffaflığı Azalt açıkken sekme seçimi ve pencere geçişi düzleşmek yerine macOS’un buzlu gösterdiği camı korur.
- **Liquid Glass:** Gizli Ayarlar’daki uygulama çubuğu, Hareketi Azalt açıkken de camın belirme efektiyle görünür ve kaybolur.
- **Komut Çubuğu:** Panel, diğer yüzen paneller gibi Liquid Glass ile çizilir ve Liquid Glass ayarını izler.
- **Dock Önizlemeleri:** Panel, diğer yüzen paneller gibi Liquid Glass ile çizilir ve Liquid Glass ayarını izler.
- **Uygulamalar:** Kaldır…, Kalıcı Olarak Sil… ve Tamamen Kaldır… düğmeleri öne çıkan değil kırmızı, sade düğmelerdir; silen bir işlem asıl işlem gibi görünmez.
- **SSH Yöneticisi:** Host formunun üstündeki dosya uyarıları cam yerine renkli kartlardır.

### Changed
- **Genel Bakış:** Başlıktaki rozet yalnızca neredeyse dolu disk ya da aşırı ısınma gibi kritik sorunlarda uyarır; aksi halde her şeyin yolunda olduğunu söyler.

### Fixed
- **Unutulan Süreçler:** Terminaldeki bir Claude Code ya da Codex oturumu, başlattığı derleme ve testlerle birlikte durdurulmaz; yalnızca o işler durdurulur.
- **Unutulan Süreçler:** Yoğun çalıştığı sürede yazdığın bir terminal sekmesindeki iş artık unutulmuş diye listelenmez.
- **Unutulan Süreçler:** Bulunan iş, işlemciyi kullanan sürecin adıyla gösterilir; nerede çalıştığı ve terminaline son ne zaman yazdığın da yazar.
- **Unutulan Süreçler:** Durdurma onayı kaç sürecin duracağını ve başlıcalarını söyler; bir terminal sekmesindeki işin duracağını açıkça belirtir.
- **Unutulan Süreçler:** Terminalde, ajan oturumunda ya da bir uygulamada çalışan işi durdurmak her zaman onay ister; bildirimler artık Durdur sunmaz.

### Removed
- **Genel Bakış:** Ağ Hızı ve Temizlik kutuları kaldırıldı; hız testi ve Disk Temizleyici kendi sayfalarında duruyor.

## 1.4.1 — December 10, 2026

### Fixed
- **Disk Temizleyici:** Küçült ve Arşivle, bir uygulamanın kendi klasörü ve her an yazılabilen Android emülatör aygıtları için artık sunulmaz.
- **Disk Temizleyici:** Küçült, bir dosyanın adı çok uzun olduğunda klasördeki öbür dosyaları sıkıştırır; yarıda durursa o ana kadar kazandığı yeri gösterir.
- **Disk Temizleyici:** Eski sistem günlükleri, hiçbir zaman başaramayacak bir silme yerine ne yapılacağıyla gösterilir.
- **Geliştirici:** Geri almadan sonra yeniden taşıma diskte kalan eski kopyayı hiç kullanmaz; eski kopyayı silmek yeni dosyaları artık silemez.
- **Geliştirici:** Geri kopyalayarak geri alma, diskteki kopya yoksa hiçbir şey geri kopyalanmadan başarılı demek yerine hata bildirir.
- **Geliştirici:** MacPocket bloğunun başlangıç ya da bitiş satırı silinmiş `~/.zshenv` dosyasına dokunulmaz ve bildirilir; aradaki satırlar artık kaybolmaz.
- **Geliştirici:** Yarıda durdurulan eski kopya silme artık tamamlanmış sayılmaz.
- **Fan kontrolü:** macOS bir fanı geri aldıysa sabit veya sıcaklığa göre fan profili yeniden uygulanır.
- **Fan kontrolü:** Fanlar macOS’te kalırsa, örneğin Mac çok ısındığında, nedeni düz yazıyla gösterilir.
- **Uyanık Tut:** Pil sınırı, izleme duraklatılmışken veya karşılaştırma testi çalışırken de oturumu sonlandırır.
- **Güç Merkezi:** Pencere simge durumundayken ya da örtülüyken ölçüm yapmayı bırakır.
- **Güç Merkezi:** Sıcaklık, gerilim ve fan değerleri uygulama diline uyar; Maksimum kapasite Sistem Ayarları’ndakiyle aynıdır.
- **Pano:** Hariç tuttuğun uygulamalardan kopyalanan görseller artık diske kaydedilmez ve bellekte tutulmaz.
- **Hava Durumu:** Bozuk bir hava durumu yanıtı artık uygulamanın kapanmasına yol açmaz.
- **Bağlantı Tanılama:** Kesinti geçmişi, MacPocket’in kapalı olduğu saatleri artık kesinti olarak kaydetmez.
- **Ağ Trafiği:** Bir uygulama kapandığında oturum toplamı artık düşmez.
- **Wi-Fi:** macOS boş bir sinyal değeri döndürdüğünde sayfa artık kısa süreliğine "bağlı değil" göstermez.
- **Wi-Fi:** Başarısız bir tarama 2 saniyede bir değil, 30 saniyede bir yeniden denenir.
- **Yerel Ağ:** Bir cihazın web sayfası başlığını okuma birkaç saniye sonra durur; görüntü akıtan bir kamera onu meşgul edemez.
- **Wi-Fi:** Kanal sütunu, değeri ve grafiği İngilizcede “Source” yerine “Channel” olarak adlandırılır.
- **Sistem İzleme:** Bellek dağılımı Türkçede İngilizce “Wired” yerine “Kalıcı bellek” gösterir.
- **Araçlar:** Base64 ve URL aracı İngilizcede “Resume” yerine “Decode”, JSON aracı “Minimize” yerine “Minify” der.
- **Arayüz:** Pano, Raf, Hız Testi ve diğer sayfalardaki Temizle düğmeleri İngilizcede “Clean” yerine “Clear” der.
- **Performans:** Disk video uyumu tablosunda kayıt sütunu İngilizcede “Storage” yerine “Recording” olarak görünür.
- **Disk Temizleyici:** Sistem Verisi’nde dosyaları sıkıştırarak saklayan eylem İngilizcede “Minimize” yerine “Shrink” der.
- **Geliştirici:** Bekliyor rozeti İngilizcede “Sleeping” yerine “Waiting” der.
- **Yerel Ağ:** Cihazın üreticisi İngilizcede “Developer” yerine “Manufacturer” olarak görünür.
- **Sistem İzleme:** Boş bellek göstergesi İngilizcede “Empty” yerine “Free” der.
- **Ekran Parlaklığı:** Saat seçicileri ve grafik eksenleri İngilizcede “Clock” yerine “Time” der.
- **Güç Zamanlaması:** Saat seçicisi İngilizcede “Clock” yerine “Time” der.
- **Port Yöneticisi:** Durdurma penceresindeki düğme İngilizcede “Quit” yerine “Stop” der.

### Security
- **Yerel Ağ:** VPN ya da başka bir bağlantı üzerinden ulaşılan eklenmiş bir aralığı taramak, trafiğini artık yerel ağ üzerinden korumasız göndermiyor.
- **Disk Yöneticisi:** Yönetici yetkisiyle kaldırılan bir öğe, parola penceresi açıkken yolu değişse bile yalnızca denetlenen klasörden silinir.
- **Uygulamalar:** Yönetici yetkisiyle kaldırılan bir uygulama ya da artık dosya, yolu bu arada değişse bile yalnızca denetlenen klasörden silinir.
- **Hosts Dosyası:** Parola penceresi açıkken geçici kopya değiştirilse bile dosyaya yalnızca MacPocket’in hazırladığı metin yazılır.
- **Hosts Dosyası:** Bir kaydın adresi dosyaya artık fazladan alan ya da satır ekleyemiyor.
- **Hava Durumu:** Hava durumu alınırken konumun ve API anahtarların artık uygulamanın disk önbelleğine ya da çerezlerine kaydedilmez.
- **Pano:** Önceki sürümlerin hariç tuttuğun uygulamalardan kaydettiği görseller geçmiş yüklenirken silinir.

## 1.4.0 — December 9, 2026

### Features
- **Geliştirici:** Yeni Geliştirici sayfası: Xcode ve paket önbelleklerini harici diske taşı, simülatörleri yönet, git projelerini ve sunucularını gör.
- **Disk Temizleyici:** Geliştirici verilerini tanır: boştaki projelerin derleme klasörleri, birleşmiş worktree'ler, eski simülatör sürümleri, Docker ve Gradle.
- **Disk Temizleyici:** Boş alan seçtiğin eşiğin altına düşünce güvenli temizlik isteğe bağlı olarak kendiliğinden çalışır.
- **Port Yöneticisi:** Her sunucunun projesini ve türünü gösterir, tarayıcıda açar ve telefondan açmak için QR kodu verir.
- **Unutulan Süreçler:** Xcode yardımcıları, Gradle, Jupyter, Ollama ve Docker'ı adıyla gösterir; sanal makineler ve çekirdekler kendiliğinden durdurulmaz.
- **Uyanık Tut:** İsteğe bağlı "Yeniden başlatınca son durumu sürdür" ayarı, kapanma ya da yeniden başlatma sonrası Uyanık Tut'u kalan süreyle geri açar.

### Improved
- **Disk Temizleyici:** Her silme işlemi silindi, atlandı ya da başarısız olarak nedeniyle gösterilir; Güvenli satırlar silmeden hemen önce yeniden denetlenir.
- **Disk Temizleyici:** Harici APFS disklerin Çöp Kutusu listelenebilir; exFAT ve FAT diskler geliştirme için uygun değil diye işaretlenir.
- **Port Yöneticisi:** Durdurmadan önce sürecin hâlâ aynı süreç olduğu denetlenir; Ollama ya da LM Studio'da modelin bellekten çıkacağı söylenir.

### Fixed
- **Disk Temizleyici:** Simülatör verileri ve çalışma zamanları güncel Xcode sürümlerinde yine son kullanım tarihini gösterir.
- **Disk Temizleyici:** Oturumları ve kayıtlı girişleriyle bir tarayıcı profili barındıran önbellek klasörü artık güvenle temizlenebilir görünmez.
- **Disk Temizleyici:** Adlandırılmış kanal ya da soket içeren bir klasörü arşivlemek, bir saate kadar beklemek yerine nedenini söyleyerek durur.
- **Disk Temizleyici:** Küçült adı ._ ile başlayan dosyaları da sıkıştırır; kaynak çatalı olan bir dosyaya dokunmaz.
- **Disk Temizleyici:** Arşivleme adı ._ ile başlayan dosyaları da saklar; arşivleme ve geri yükleme her öğeyi denetlemeden hiçbir şeyi silmez.
- **Disk Temizleyici:** Kodlama oturum kayıtları silinirken Claude Code’un hafıza notları korunur; oturumların artık sürdürülemeyeceği önceden söylenir.
- **Disk Temizleyici:** Go modül önbelleği “go clean” ile temizlenir, salt okunur klasörler yarım silinmez; kısmen silinen öğe ne kadarının kaldığını söyler.
- **Disk Temizleyici:** Homebrew, MacPorts ve sürüm yöneticisi kurulumları açıklanır, ancak artık açıklanmayan klasör olarak silinmek üzere sunulmaz.
- **Disk Temizleyici:** Editör eklentileri, Cargo ve Go önbellekleri silmenin neye mal olacağını söyler; editör eklentileri VS Code ya da Cursor açıkken silinmez.
- **Uyanık Tut:** Bitiş saati sistem saat ayarından bağımsız olarak her zaman 07:05 gibi 24 saatlik biçimde gösterilir.
- **Disk Temizleyici:** Çöp’e Taşı seçiliyken otomatik temizlik, dosyaların Çöp’e taşındığını ve alanın Çöp boşaltılınca açıldığını söyler.
- **Disk Temizleyici:** Arşivleme, klasörü silmeden önce arşivin kaydını yazar; neredeyse dolu bir disk artık bir arşivi listesiz bırakamaz.
- **Disk Temizleyici:** Okunamayan arşiv listesinin üzerine yazılmaz, değişiklikler durur; bağlı olmayan diskteki arşivler listede kalır.
- **Arayüz:** MacPocket ⌘H ile gizlendikten sonra parlaklık göstergesi, Raf, Komut Çubuğu ve diğer kayan paneller ana pencereyi artık geri getirmiyor.

## 1.3.5 — December 8, 2026

### Features
- **Fare:** Tuşlar önceki ya da sonraki sekmeye geçebilir, sol ya da sağ kenar çubuğunu açıp kapatabilir veya ⌥ ile tıklayabilir.
- **Fare:** Sekme ve kenar çubuğu eylemleri uygulamanın kendi menü komutunu çalıştırır, uygulamanın kısayollarına uyar.
- **Trackpad:** İki parmakla döndürme sonraki ya da önceki sekmeye geçebilir; her adım bir sekme.
- **Trackpad:** Döndürme hassasiyetinin üç kademesi var; çevirmeye devam ettikçe adım atma kapatılabilir.
- **Trackpad:** Parmakları birleştirmek sekmeyi kapatabilir, ayırmak son kapatılan sekmeyi geri açabilir.
- **Trackpad:** Kıstırma hareketleri iki ya da üç parmakla yapılır.
- **Trackpad:** Dört parmakla sola ya da sağa kaydırma kenar çubuğunu açıp kapatabilir.
- **Trackpad:** İçerik parmakları izlediği için sağa kaydırma sol kenar çubuğunu getirir; yön ters çevrilebilir.
- **Trackpad:** Dört parmakla masaüstleri arasında geçiyorsan bunun yerine trackpad’in sol ya da sağ yarısına dört parmakla dokun.
- **Trackpad:** Her hareket her uygulamada farklı bir şey yapabilir.
- **Trackpad:** Seçtiğin uygulamalar trackpad hareketlerinden etkilenmez.
- **Trackpad:** Her hareketin kendi eylemi var; Değiştirme seçiliyken hareket kapalı kalır.
- **Trackpad:** Bu sürümde eklenen hareketler sen açana kadar kapalı kalır.
- **Trackpad:** Bir sistem hareketi ya da Pencere Geçişi aynı hareketi kullanıyorsa sayfa uyarır.
- **Trackpad:** Üç parmakla bastırmak orta tıklama, ⌥ ile tıklama ya da bir eylem olabilir; üç parmakla sürükleme açıkken çalışmaz.
- **Trackpad:** İstersen iki yöne de eylem atadığın uygulamalarda macOS’in yakınlaştırması ve masaüstü geçişi durur; ⌘ basılıyken macOS’inki çalışır.
- **Trackpad:** Dene kartı parmaklarını canlı, son hareketi ve öndeki uygulamada ne yapacağını gösterir.
- **Trackpad:** Deneme modu hareketleri çalıştırmadan gösterir; kartı daraltınca veya sayfadan çıkınca kapanır.
- **Trackpad:** Her hareket satırında hareketin küçük bir çizimi var; eylemi olmayan hareketler soluk görünür.
- **Trackpad:** Tüm hareketleri 15 dakika, 1 saat ya da yeniden açana dek duraklat; duraklatma yeniden başlatmadan sonra da sürer.
- **Trackpad:** Bir Kestirmeler eylemi trackpad hareketlerini duraklatır ya da sürdürür.
- **Trackpad:** İsteğe bağlı hafif bir dokunsal geri bildirim, eylemini çalıştıran her döndürme, kıstırma ve kaydırmayı onaylar.
- **Trackpad:** Kıstırma ve dört parmakla kaydırma mesafesi kısa, normal ya da uzun olabilir.
- **Trackpad:** Önerilen Ayarlar tek tıkla kullanışlı bir eylem seti atar; Varsayılanlara Dön baştan başlatır. İkisi de geri alınabilir.
- **Trackpad:** Profiller uygulamasıyla ve kaç hareketi değiştirdiğiyle listelenir; bir profil başka bir uygulamaya kopyalanabilir.
- **Trackpad:** Açık bir uygulamanın profilinde sekme ve kenar çubuğu eylemleri orada çalışacak menü komutunu ya da kısayolu gösterir.
- **Trackpad:** Trackpad hareket ayarları bir dosyaya dışa aktarılıp yeniden içe aktarılabilir.
- **Trackpad:** Kenar çubuğu eylemleri, fare tuşlarında da, artık Codeyard, Gemini ve ChatGPT’de çalışır ve Claude’un yan panelini açar.
- **Trackpad:** ChatGPT uygulamasında sekme eylemleri uygulamanın kendi sekme menü komutlarını çalıştırır.
- **Trackpad:** Uygulama listesinde arama yapılabilir ve liste tümü, özel profilliler ya da dokunulmayanlar olarak süzülebilir.
- **Trackpad:** Listedeki her uygulamanın bir anahtarı var; kapatınca orada hareketler durur, profili sonrası için saklanır.
- **Trackpad:** Araçlar sayfası hareketlerin etkin, duraklatılmış, Erişilebilirlik bekliyor ya da trackpad’siz olduğunu gösterir.
- **Trackpad:** Menü çubuğu paneli hareketler duraklatıldığında ya da Erişilebilirlik beklerken bunu ve çözüm yolunu gösterir.
- **Trackpad:** Kaydırmalar engellenirken tam ekran bir uygulamada masaüstü değiştirmek için ⌘ ipucu çıkar; en fazla 3 kez.
- **Trackpad:** Yeni eylem Kapatılanı aç, yoksa yeni sekme: son kapatılan sekmeyi açar, yoksa yeni sekme açar.
- **Trackpad:** Önerilen Ayarlar’da parmakları ayırmak artık kapatılan sekmeyi geri açar, kapatılan yoksa yeni sekme açar.

### Improved
- **Trackpad:** Hareketleri tanımak her dokunma güncellemesinde eskisinin üçte biri kadar iş gerektiriyor; parmaklar trackpad’deyken daha az işlemci harcanır.
- **Ayarlar:** Dışa aktarma ve sıfırlama açıklamaları, fare ve trackpad ayarlarının da dahil olduğunu söylüyor.
- **Yenilikler:** Düzeltmeler ve önceki sürümler dahil her bölüm katlanmadan tam olarak görünür.

### Fixed
- **Pano:** Okunamayan geçmiş dosyası bir sonraki kopyalamada silinmek yerine history.unreadable.json olarak saklanır.
- **Hava Durumu:** Sıfırın hemen altındaki sıcaklıklar -0°C yerine 0°C görünür.

## 1.3.4 — December 7, 2026

### Improved
- **Yenilikler:** Her değişiklik büyük ikonlar olmadan, tireyle başlayan tek bir satırdır.
- **Yenilikler:** Yeni, iyileştirilen, değişen ve kaldırılan maddeler ayrı başlıklar altında.

### Fixed
- **Fare:** Fare Tuşları sayfası, araç açıkken artık her saniye yeniden çizilmez.
- **Fare:** Bir tuş ya da kısayol kaydederken macOS MacPocket’i duraklatırsa fare tuşları artık çalışmaya devam eder.
- **Gizli Ayarlar:** Finder’da ya da Terminal’de yapılan bir değişiklik, MacPocket’e döndüğünde sayfada hemen görünür.
- **Fare:** Kaydırma ayarları, Erişilebilirlik izni verildiğinde ya da geri alındığında MacPocket’i öne getirmeden uyum sağlar.
- **Fare:** macOS kaydırma olaylarını vermezse Kaydırma sekmesi bunu söyler ve Yeniden Dene sunar.

## 1.3.3 — December 6, 2026

### Features
- **Unutulan Süreçler:** MacPocket, kimse bakmazken yarım saat boyunca bir çekirdeği meşgul eden işleri fark eder.
- **Unutulan Süreçler:** Günler önce açılmış bir simülatör, bir testin geride bıraktığı başsız tarayıcı ya da terminali kapatılmış bir geliştirme sunucusu bunlara örnektir.
- **Unutulan Süreçler:** Uygulamaların, macOS’un kendisi ve açık bir terminalde ya da düzenleyicide çalışan hiçbir şey otomatik olarak durdurulmaz.
- **Unutulan Süreçler:** Her süreç durdurulmadan önce yeniden denetlenir; bir simülatör de düzgünce kapatılır.
- **Unutulan Süreçler:** MacPocket’in bulduğu işler Sistem İzleme › Görev Yöneticisi’nin en üstünde, Genel Bakış’ta ve menü çubuğu panelinde görünür.
- **Unutulan Süreçler:** Bir bildirim Durdur, Çalışmaya devam etsin, 1 saat duraklat ve Hep yok say seçeneklerini sunar.
- **Unutulan Süreçler:** Ayarlar › İzleme’de eşiği, süreyi ve her süreç türü için ne olacağını seçersin: kapalı, bildir ya da otomatik durdur.
- **Unutulan Süreçler:** Ayarlar › İzleme’de hep yok sayılanlar listesi ve son 50 durdurmanın geçmişi de yer alır.

## 1.3.2 — December 6, 2026

### Features
- **Güncellemeler:** Arka planda bulunan yeni sürüm artık kendiliğinden bir pencere açmıyor.
- **Güncellemeler:** Kenar çubuğunun altında ve menü çubuğu panelinin alt şeridinin üstünde küçük bir bildirim olarak görünür.
- **Güncellemeler:** İndirildiğinde tek tıkla yeni sürümle yeniden başlatırsın.
- **Güncellemeler:** Performans testi, Homebrew işlemi, kaldırma, dosya silme ya da ekran kaydı sürerken yeniden başlatma bekler ve nedenini söyler.
- **Güncellemeler:** Ayarlar › Genel › Güncellemeler, MacPocket’in güncel olup olmadığını ya da son denetimin neden başarısız olduğunu gösterir.
- **Güncellemeler:** Yeniden başlatmayı iptal edersen güncelleme, MacPocket’ten bir sonraki çıkışında kurulur.
- **Güncellemeler:** Ekran kaydı sürerken çıkmak artık önce sorar.
- **Yenilikler:** Bir güncellemeyle yeniden başlattığında Yenilikler penceresi, sahip olduğun sürümden bu yana nelerin değiştiğini listeler.
- **Yenilikler:** Her yeni özelliğin ona giden bir Aç düğmesi vardır; düzeltmeler ve önceki sürümler katlanmış durur.
- **Yenilikler:** Çıkışta kurulan bir güncelleme bunun yerine Genel Bakış’ta bir kart gösterir.
- **Yenilikler:** Yenilikler her zaman MacPocket menüsünde ve Ayarlar › Hakkında’dadır.
- **Yenilikler:** Değişiklik Günlüğü artık macpocket.app’teki değişiklik günlüğünü açar.

### Improved
- **Güncellemeler:** MacPocket Türkçe çalışırken güncelleme penceresi sürüm notlarını Türkçe gösterir.

### Changed
- **Güncellemeler:** Yeni sürümler varsayılan olarak arka planda indirilir ve MacPocket’ten çıktığında kurulur; MacPocket kendi kendine yeniden başlamaz.
- **Güncellemeler:** Arka planda indirmeyi Ayarlar › Genel › Güncellemeler’den kapatabilirsin; orada daha önce yaptığın seçim korunur.

### Security
- **Güncellemeler:** MacPocket güncellemenin yanında güncelleme listesinin imzasını da denetler ve yolda değiştirilmiş her şeyi reddeder.

## 1.3.1 — December 6, 2026

### Features
- **Başlangıç Öğeleri:** Sayfa, uygulamaların kendi paketlerinde taşıdığı giriş öğelerini ve yardımcıları da listeler.
- **Başlangıç Öğeleri:** Üzerinde işlem yapabileceğin öğeler, macOS’un ve uygulamaların yönettiklerinden ayrı gösterilir.
- **Başlangıç Öğeleri:** Kendi ajanlarını yerinde açıp kapatabilirsin; programı silinmiş kalıntılar işaretlenir.
- **Başlangıç Öğeleri:** Kendi kalıntıların ve bozuk dosyaların onaydan sonra Çöp Sepeti’ne taşınabilir.
- **Başlangıç Öğeleri:** Tüm kullanıcılar için kurulmuş kalıntılar ve bozuk dosyalar için onları kaldıran Terminal komutu kopyalaman için gösterilir.
- **Uygulama Dondurucu:** Sayfa kaç uygulamanın dondurulduğunu “Tümünü çöz” düğmesiyle birlikte gösterir.
- **Uygulama Dondurucu:** Bir kural, uygulamasını yalnızca Mac pille çalışırken dondurabilir.
- **Uygulama Dondurucu:** Ses çalan ya da kaydeden uygulamalar hiçbir zaman dondurulmaz.
- **Uygulama Dondurucu:** Terminaller ve kod düzenleyiciler gibi dondurulamayan uygulamalar nedeniyle listelenir.
- **Uygulama Dondurucu:** Bir uygulamanın çalışan iki kopyası varsa her birinin konumu ve sürümü gösterilir.

### Improved
- **Araçlar:** Hızlı İşlemler’in Araçlar sayfasında, Sistem ve Bakım altında kendi kutucuğu var. Önceden yalnızca Genel Bakış’tan ve Komut Çubuğu’ndan açılabiliyordu.

### Changed
- **USB ve Thunderbolt:** Kablo Etki Haritası, sayfanın “Çıkarırsam ne olur?” paneline dönüştü.
- **USB ve Thunderbolt:** Bir USB aygıtı ya da Thunderbolt bağlantı noktası seçtiğinde, kablosuna bağlı diskleri, açık dosyaları, ağ oturumlarını ve ekranları görürsün.
- **USB ve Thunderbolt:** Çıkarma işi Disk Yöneticisi’ne bırakılır; Thunderbolt SSD’nin diski kendi kablosunun altında listelenir.
- **USB ve Thunderbolt:** Eski aracın bağlantıları, sık kullanılanları ve son açılan sayfası USB ve Thunderbolt’u açar.

### Fixed
- **Başlangıç Öğeleri:** Tüm Mac için kapatılmış daemon’lar ve arka planda çalışmasına izin verilmemiş öğeler artık açık görünmüyor.
- **Başlangıç Öğeleri:** Başlangıç klasörlerindeki bozuk, boş ya da okunamayan dosyalar sessizce atlanmak yerine listelenir.
- **Başlangıç Öğeleri:** Öğeler, bulunabildiğinde ait oldukları uygulamanın adı ve simgesiyle gösterilir.
- **Gizli Ayarlar:** Pencere yeniden boyutlandırma hızı kaydırıcısını en hızlı konuma getirmek artık her Uygula işlemini başarısız kılmıyor.
- **Ayarlar:** Bir güncelleme bir seçenek eklediğinde ya da değiştirdiğinde, önceki sürümün kaydettiği araç ayarları artık sıfırlanmıyor.
- **Hızlı İşlemler:** “Diskleri çıkar”, meşgul bir diskin bağlantısı kesilirken artık MacPocket’i dondurmuyor.
- **Hızlı İşlemler:** “Diskleri çıkar” önce çıkaracağı diskleri listeler, sonra çıkarılamayan her diski ve onu tutan uygulamayı adıyla söyler.
- **Hızlı İşlemler:** Uyutma ve Çıkarma onaylarında “Bir daha sorma” seçeneği var; Masaüstü Simgeleri kutucuğu da notunu artık kesmiyor.
- **Kapatma Koruması:** ⌘Q ve ⌘W artık Türkçe-F ya da AZERTY gibi klavye düzenlerinde de korunuyor.
- **Kapatma Koruması:** Erişilebilirlik iznini vermek ya da geri almak yeniden başlatmadan etkili olur; sayfa gerçek durumu gösterir.
- **Bakım:** “Dock, Finder ve Menü Çubuğu”, Finder çalışmıyorken de Dock’u ve menü çubuğunu yeniden başlatır.
- **Araçlar:** Araçlar sayfasında arama, araçları İngilizce adlarıyla ve Türkçe harfler olmadan yazılan Türkçe adlarıyla da bulur.
- **Güç Zamanlaması:** Tek seferlik bir olay eklemek ya da iptal etmek, yinelenen zamanlamadaki kaydedilmemiş değişiklikleri artık silmiyor.
- **Güç Zamanlaması:** Hiçbir gün seçilmeden açılan bir olay artık kaydedilemiyor.
- **USB ve Thunderbolt:** Thunderbolt aygıtının bağlantı hızı macOS 27’de yeniden, bağlantının gerçekten çalıştığı hız olarak gösteriliyor.
- **USB ve Thunderbolt:** SSD gibi yalnızca Thunderbolt olan bir aygıtı takmak ya da çıkarmak, Yenile’ye basmadan sayfayı günceller.
- **Uygulama Dondurucu:** “Şimdi dondur”, bir uygulamayı sen öne getirene ya da çözene kadar dondurulmuş tutar.
- **Uygulama Dondurucu:** Safari, Mail ve web sayfası gösteren diğer uygulamalar artık tamamen durur.
- **Uygulama Dondurucu:** Terminaller, kod düzenleyiciler ve MacPocket’in kendisi artık dondurulamıyor.
- **Uygulama Dondurucu:** MacPocket beklenmedik biçimde kapanırsa bir sonraki açılış dondurulmuş bıraktığı her şeyi çözer.
- **Uygulama Dondurucu:** Dondurulmuş uygulamalar oturum kapatma, yeniden başlatma ve kapatmadan önce çözülür.

### Removed
- **Araçlar:** Sistem Raporları kaldırıldı; bilgileri Sistem İzleme’de, Güç Merkezi’nde ve Disk Yöneticisi’nde gösteriliyor.
- **Araçlar:** Eski bağlantılar ve hatırlanan son araç Sistem İzleme’yi açar.
- **Araçlar:** Arayüz başına paket ve hata sayaçları ile açık dosyalar listesi artık gösterilmiyor.

## 1.3.0 — December 6, 2026

### Features
- **Menü Çubuğu Düzenleyici:** Her uygulamanın simgeleri üç gruptan birine girer: görünür, gizli (genişletildiğinde gösterilir) ya da her zaman gizli.
- **Menü Çubuğu Düzenleyici:** Gizli simgeler denetimi isteğe bağlıdır ve simgesi seçilebilir.
- **Menü Çubuğu Düzenleyici:** Genel bir kısayol, “Tümünü Geçici Göster” ve menü çubuğu panelindeki liste de simgeleri gösterir.
- **Menü Çubuğu Düzenleyici:** Gösterilen simgeler seçtiğin süreden sonra yeniden gizlenir; daraltılmış seçim yeniden başlatmadan sonra korunur.
- **Menü Çubuğu Düzenleyici:** Simgeleri MacPocket’in listesinden sürükleyerek, taşıma düğmeleriyle ya da VoiceOver ile sıralarsın; MacPocket gerçek simgeyi taşır ve denetler.
- **Fare:** Tuşlar, Kaydırma ve İmleç sekmeleri olan tek bir Fare aracı.
- **Fare:** Tuşlar artık Mission Control’ü, Uygulama Exposé’yi, masaüstünü ve Uygulamalar’ı açabilir, Spaces arasında geçebilir.
- **Fare:** Tuşlar ayrıca sekme kapatıp açabilir ve yeniden açabilir, medyayı ve ses düzeyini denetleyebilir, orta tık gönderebilir.
- **Fare:** Kaydırma’da dikey ve yatay hız ayrıdır; ⌥ daha hızlı, ⇧ yana kaydırır.
- **Fare:** İmleç fare hızını ayarlar ve hızlanmayı kapatabilir; kapatıldığında özgün ayarlar geri gelir.
- **Trackpad:** Yeni Trackpad aracı üç ve dört parmakla dokunmaya eylem atar (varsayılan olarak orta tık) ve macOS aynı hareketi kullandığında uyarır.
- **Dock Önizlemeleri:** Önizlemeler küçük, orta ya da büyük olabilir; pencereler son kullanıma, ada ya da açılış sırasına göre sıralanabilir.
- **Dock Önizlemeleri:** Küçültülmüş pencereler gösterilebilir; 1–9 bir pencereye geçer.
- **Dock Önizlemeleri:** ⌘W ve M kapatır ve küçültür, orta tık kapatır; bir menü Yeni Pencere, Tümünü Gizle ve Çık seçeneklerini sunar.
- **İstatistik Çubuğu:** Bluetooth modülü, pili en düşük olan yerine seçtiğin bir aksesuarı gösterebilir.
- **İstatistik Çubuğu:** Gizlenen aksesuarlar menü çubuğu değerine ve bildirimlere girmez, ama yeniden gösterilebilsinler diye listede kalır.
- **İstatistik Çubuğu:** Gösterilen aksesuar şarj olurken değerin yanında bir şimşek görünür.

### Changed
- **Araçlar:** Araçlar dört kategoride toplandı: Masaüstü ve Verimlilik, Ekran ve Ses, Giriş ve Aygıtlar, Sistem ve Bakım.
- **Araçlar:** Fare Tuşları ve Fare Kaydırma, Fare aracı oldu; bağlantıları ve sık kullanılanları onun sekmelerini açar.
- **İstatistik Çubuğu:** Bluetooth pilleri tümüyle İstatistik Çubuğu › Bluetooth’ta: her aksesuarın düzeyleri ve düşük pil uyarısı burada.
- **İstatistik Çubuğu:** Paneldeki “Bluetooth Pilleri…” düğmesi o modülü açan “Ayarlar…” oldu.

### Fixed
- **Menü Çubuğu Düzenleyici:** Gizli simgeler MacPocket yeniden başladıktan sonra artık yeniden görünmüyor; listeden açılan bir simge sonrasında yeniden gizlenir.
- **Dock Önizlemeleri:** Eski ayarlar bir güncellemeden sonra sıfırlanmak yerine korunur; Dock simgesine tıklamak önizlemesini artık hemen yeniden açmıyor.
- **İstatistik Çubuğu:** Bluetooth eşiğini değiştirmek ya da bir aksesuarı gizlemek aynı düşük pil bildirimini artık yeniden göndermiyor.
- **İstatistik Çubuğu:** Giriş İzleme izni verildikten sonra Logitech pil düzeyleri beş dakika yerine bir dakika içinde görünür.
- **İstatistik Çubuğu:** Gelip giden AirPods ve Logitech aksesuarları daha çabuk, liste açıldığında ise hemen gösterilir.
- **İstatistik Çubuğu:** Bluetooth pil düzeyleri artık anlamsız bir ondalık basamak göstermiyor; VoiceOver her aksesuarın düzeylerini şarj, düşük ve gizli durumuyla okur.

### Removed
- **Araçlar:** Bluetooth Pilleri sayfası; eski bağlantısı İstatistik Çubuğu › Bluetooth’u açar.

## 1.2.2 — December 2, 2026

### Features
- **Performans:** MacPocket Puanı’nın yanındaki “Nasıl hesaplanır?”, puanı ekrandaki sonuçtan alınmış bir örnekle açıklar.
- **Performans:** Her testin referans Mac’le karşılaştırmasını, grubun geometrik ortalamasını, genel puanı ve diskin neden ayrı puanlandığını gösterir.
- **Performans:** Her sonuç, testin günlük kullanım için ne anlama geldiğini ve referans Mac’le nasıl karşılaştırıldığını tek satırda söyler.
- **Performans:** Bir anahtar bunun yerine karşılaştırılan çalıştırmaya göre değişimi gösterir; ham çıktı ve tüm disk testleri bir tık uzakta kalır.
- **Performans:** Her sürücü kartı, Apple’ın yayımladığı ProRes veri hızlarına göre sürücünün 4K ve 8K ProRes oynatma ve kayıt için yeterliliğini gösterir.
- **SSH Yöneticisi:** “SSH Yedeği Al…”, config’i, Include dosyalarını, anahtarları ve known_hosts’u seçtiğin yeni ve yalnızca sana açık bir klasöre kopyalar.
- **SSH Yöneticisi:** “Yedekten Geri Yükle…” yedeği yeni bir Mac’e geri getirir ve hiçbir şeyin üzerine yazmaz.
- **SSH Yöneticisi:** Geri yüklenen anahtarlar ve Include dosyaları yalnızca sahibine açık izinler alır; eksik known_hosts girdileri eklenir.
- **SSH Yöneticisi:** Geri yüklemeden sonra bir rapor her anahtar çiftini, her hostu ve izinleri denetler, anahtarları ajana ve Anahtar Zinciri’ne ekler.
- **SSH Yöneticisi:** İzin denetimi, ssh’in reddedeceği SSH dosyalarını bulur ve tek tıkla düzeltir.
- **SSH Yöneticisi:** İzin düzeltmesi yalnızca izin kiplerini değiştirir, sembolik bağlantıları asla izlemez ve hiçbir şeyi silmez.
- **SSH Yöneticisi:** SSH Ayarları’nda config ve known_hosts yollarının yanında “Finder’da Göster”.

### Changed
- **SSH Yöneticisi:** Araç çubuğundaki kaydedilmemiş değişiklik durumu artık test sonuçlarına sıkışmıyor ve kaydetme incelemesini açar.
- **SSH Yöneticisi:** Kaydedilecek bir şey varken Kaydet, araç çubuğunun öne çıkan düğmesi olur.
- **SSH Yöneticisi:** İçe aktarma, kaynağın known_hosts girdilerini de getirir.
- **SSH Yöneticisi:** Anahtarı bu Mac’tekinden farklı olan bir host çakışma olarak listelenir ve yalnızca sen seçersen eklenir.
- **SSH Yöneticisi:** Her kayıtta alınan yedeklerin adı Kayıt Geçmişi oldu; böylece tam bir SSH yedeğiyle karıştırılmıyorlar.
- **SSH Yöneticisi:** `Host *` bloğu takma ad yerine “Desen” ve ne işe yaradığını gösterir.

### Fixed
- **Genel Bakış:** Hızlı Ayarlar’daki anahtarın adı artık “Gizli dosya ve klasörler”; Finder’da gizli dosyaları ve Library gibi gizli klasörleri gösterir.
- **SSH Yöneticisi:** ~/.ssh/config olmayan bir Mac’e içe aktarmak ya da ilk hostu eklemek artık başarısız olmuyor; dosya yalnızca sana açık oluşturulur.
- **Genel Bakış:** Pano geçmişi kapalıyken sistem panosunu temizlemek önce sorar, çünkü içerik geri getirilemez.
- **Araç çubuğu:** Yenile, duraklat ve yenileme aralığı yalnızca canlı izleme gösteren sayfalarda görünür: Genel Bakış, Sistem İzleme, Güç ve İstatistik Çubuğu.
- **Araç çubuğu:** Ayarlar düğmesi araç çubuğunda yalnızca kenar çubuğu gizliyken görünür.

### Removed
- **SSH Yöneticisi:** config, known_hosts ve içe aktarma klasörü için iCloud indirme desteği.

## 1.2.1 — December 1, 2026

### Features
- **İstatistik Çubuğu:** “Yalnız simgeler”, her menü çubuğu öğesini ve açtığı panelin sekmelerini en az yer kaplayacak biçimde yalnızca simgeleriyle gösterir.
- **İstatistik Çubuğu:** Genel sayfası artık açılır menülerle sıkı bir ayar listesi.
- **İstatistik Çubuğu:** “Tüm öğeler” metin boyutu, etiket, simge, renk kuralı, vurgu rengi ve ondalıkları her öğe için tek seferde ayarlar; farklı olduklarında “Karışık” görünür.
- **İstatistik Çubuğu:** Panel seçenekleri sekme stilini, yüksekliğini, açılış sekmesini ve hangi sekmelerin görüneceğini menü çubuğu öğelerini kapatmadan seçer.
- **İstatistik Çubuğu:** Her modülün ayarlarındaki stil satırları da açılır menü oldu.
- **İstatistik Çubuğu:** Gruplu öğenin sabit simge stili başka bir simge kullanabilir: galeriden birini seç ya da herhangi bir SF Symbol adını yaz.
- **Uyanık Tut:** Menü çubuğu öğesi fincan, göz, ay, ampul ya da şimşek kullanabilir; kapalıyken çizgili, uyanıkken dolu görünür.
- **Uyanık Tut:** Menü çubuğu öğesine sağ tıklamak, en son seçtiğin süreyle uyanık tutmayı başlatır ya da durdurur.
- **Uyanık Tut:** Mac’i günün belirli bir saatine kadar uyanık tut, örneğin “18:30’a kadar” (o saat geçtiyse ertesi gün).
- **Uyanık Tut:** Güç sayfası ve menü çubuğu süreyi Başlat düğmesi olan tek bir açılır menüden seçer; menü son seçimi hatırlar.
- **Uyanık Tut:** Pil koruması, pille çalışırken şarj %10, %20 ya da %30’a düştüğünde oturumu bitirir ve nedenini söyler.
- **Uygulamalar:** Sayfa; uygulamaların, güncellemelerin, 90 gündür açılmamış uygulamaların, kalıntıların ve İndirilenler ile Masaüstü’ndeki yükleyicilerin özetiyle açılır.
- **Uygulamalar:** Özetin her bölümünde bir İncele düğmesi ve tek bir ana eylem var.
- **Uygulamalar:** “Uygulamaları Yönet”, Kaldırıcı, Güncelleyici ve Artıklar bölümleri olan bir yönetici açar.
- **Uygulamalar:** Yöneticide sayılarıyla süzgeçler, arama ve ada, boyuta ya da son kullanıma göre sıralama var.
- **Uygulamalar:** Yöneticideki kontrol listesi işaretlenen uygulamaları birlikte kaldırır.
- **Performans:** MacPocket arka plandayken bir performans ya da stres testi bittiğinde, bir bildirim puanı ya da kararlılığı bildirir.
- **Onaylar:** Uygulama, yükleyici dosyası ve kalıntı kaldırma, rafı temizleme ve kesinti geçmişini temizleme onaylarında “Bir daha sorma” kutusu var.
- **Onaylar:** Ayarlar › Genel › Onaylar, gizlenen onayları yeniden gösterir.

### Changed
- **Uygulamalar:** Uygulama kaldırma, kalıntı ve yükleyici dosyası silme her zaman kalıcıdır; böylece yer hemen geri gelir.
- **Uygulamalar:** Çöp Sepeti seçeneği bu sayfadan kalktı.
- **Uygulamalar:** Her onay neyin gideceğini adıyla söyler ve geri alınamayacağını belirtir.
- **Uygulamalar:** Boyutlar, son kullanım ve imzalar arka planda ölçülür ve hatırlanır; böylece liste hemen görünür ve ilerledikçe dolar.

### Fixed
- **Ağ tanılama:** Trafik geçerken ping’i yanıtlamayan bir modem, yeşil onay olmadan “Ping’e kapalı” olarak görünür.
- **Ağ tanılama:** Sonuç artık böyle bir modemin yanıt verdiğini söylemiyor ve suçu zayıf Wi-Fi sinyaline yüklemiyor.
- **Ağ tanılama:** Ağ geçidi yokken sonuç artık modemin çalıştığını söylemiyor.
- **Ağ tanılama:** Her adım VoiceOver’a sorunsuz mu yoksa hatalı mı olduğunu söyler.
- **Wi-Fi:** macOS bağlantı hızı bildirmediğinde “0 Mb/s” yerine “—” gösterilir.
- **Wi-Fi:** Gizli bir BSSID için Konum izni gerektiği söylenir.
- **Wi-Fi:** Yer tutucu bir ölçüm (−128 dBm) artık Wi-Fi sayfasında, menü çubuğunda ya da tanılamada yanıp sönmüyor; son gerçek ölçüm kalır.
- **Sürücüler:** Sürücüden yavaş bir bağlantı (“Darboğaz: PCIe 3.0 ×4”) uyarı olarak değil bilgi olarak gösterilir ve Disk Yöneticisi’nde üzerine gelince kendini açıklar.
- **Sürücüler:** VoiceOver rozet simgelerini artık sesli okumuyor.
- **Güç:** Zamanı geçmiş zamanlanmış güç olayları artık yaklaşan olarak listelenmiyor.
- **Sensörler:** DC giriş gücü yardımı artık dönüşüm kayıplarını içerdiğini iddia etmiyor; neyi ölçtüğü modele göre değişir.
- **Disk:** macOS’un kendiliğinden boşaltabileceği alanın adı “temizlenebilir” oldu ve Disk Temizleyici’nin temizleyebildiklerinden ayrı tutulur.
- **Sağlık:** Disk eğilimi uyarısı “Disk neredeyse dolu” yerine diskin ne zaman dolabileceğini söyler (“yaklaşık 12 günde”).
- **Sağlık:** Disk eğilimi uyarısının ayrıntısı tahminin nasıl yapıldığını açıklar.
- **Yerel ağ:** Ağda bulunan ve ping’i yanıtlamayan bir modem “Yanıt yok” yerine “Ping’e kapalı” olarak görünür.
- **Performans:** “Başlat”, “0 sn” tahmin etmek yerine neden kullanılamadığını söyler (test yok ya da disk testi için sürücü yok).
- **Performans:** Çalıştırma uyarıları Testler sekmesinde kalır ve “Durduruldu” kapatılabilir.
- **Performans:** Tek bir sonucu silmek önce sorar.
- **Performans:** Geçmiş grafiği eksenini puanlara uydurur ve yalnızca geçerli test sürümünü çizer.
- **Performans:** Puan çubukları hızlı Mac’lerde artık 2.000’de dolmuyor.
- **Performans:** Karşılaştırma menüsü çalıştırmaları birbirinden ayırır ve kullanılanı işaretler.
- **Performans:** Eski bir sonuç bunu söyler ve en yeniye dönüş yolu sunar.
- **Performans:** Puanlanmayan test dosyası boyutları çalıştırmadan önce işaretlenir.
- **Performans:** Kopyalanan özet, genel bir liste yerine sonucu düşürmüş olabilecek koşulları adıyla söyler.
- **Performans:** Daha yeni bir sürümün yazdığı geçmiş, ek alanlarını ve tarihe göre sırasını korur.
- **Performans:** İlk seçilen sürücü başarısız olduğunda ölçüm yapabilen sonraki sürücü puanlanır.
- **Performans:** Dosya sistemi tam boşaltmayı desteklemeyen sürücüler (bazı FUSE/NTFS sürücüleri) başarısız olmak yerine fsync’e döner.
- **Erişilebilirlik:** Performans sayfasında test dosyası açılır menüsünün bir adı var; puan çubukları, stres kutucukları ve disk hücreleri değerlerini okur.
- **Erişilebilirlik:** Performans sayfasındaki süs simgeleri gizlenir ve VoiceOver puanı kurulumdan önce okur.
- **Durum renkleri:** Her ekran artık tek bir sınır kümesi kullanıyor; böylece aynı ölçüm bir sayfada turuncu, ötekinde normal görünmüyor.
- **Durum renkleri:** Ortak sınırlar: disk %90/%95 doluluk, sıcaklık 80/95 °C, pil %20/%10, Wi-Fi −70/−80 dBm ve takas 2/8 GB.
- **Durum renkleri:** Bir menü çubuğu öğesinin kendi sınırları, ayarlandıysa o öğe için geçerli olmaya devam eder.
- **Durum renkleri:** Tam şarjlı bir Bluetooth aygıtı ya da en yüksek hızdaki bir fan, menü çubuğu panellerinde artık turuncu ya da kırmızı çizilmiyor.
- **Bellek baskısı:** macOS’un tanımlamadığı bir düzey, bellek kartında “Kritik” yerine her yerde “Bilinmiyor” olarak görünür.
- **Wi-Fi:** “Orta” ve “Zayıf”, sinyalin turuncuya ve kırmızıya döndüğü noktalarda, −70 ve −80 dBm’de başlar.
- **Uygulamalar:** Bir uygulama klasöründeki sembolik bağlantılı bir uygulama, hemen ardından listelenen klasördeki uygulamaları artık gizlemiyor.
- **Disk Yöneticisi:** Finder’ın hemen çıkarabildiği bir APFS sürücüsünü (çoğu harici SSD) çıkarmak artık “kullanımda” hatasıyla başarısız olmuyor.
- **Disk Yöneticisi:** Çıkarıldıktan sonra kasası bağlı kalan bir sürücü, yeniden Çıkar önermek yerine “Çıkarıldı · kabloyu çekebilirsin” olarak işaretlenir.
- **Arama alanları:** Arama alanları, sen yazarken sistemin odak halkasını gösterir.
- **Metin alanları:** Bir pencerenin boş bir yerine tıklamak metin alanındaki düzenlemeyi bitirir; böylece imleç artık orada kalmıyor.
- **Araçlar:** Pratik araçların metin kutuları ve bir AI hesabının adı, düzenlerken odak halkasını gösterir.
- **Raf ve Ağ:** Rafın sabitlenmemiş öğelerini ya da internet kesinti geçmişini temizlemek artık önce sorar ve neyin silineceğini söyler.
- **Raf ve Ağ:** Bir raf öğesini ya da bir internet kontrol kuralını kaldırmak yıkıcı işlem olarak işaretlenir.
- **Erişilebilirlik:** Ekran görüntüsü geçmişi kutucuklarındaki “…” menüsünün VoiceOver için bir adı var.
- **Erişilebilirlik:** Esc, menü çubuğunun bağlantı ekleme panelini kapatır.
- **Uygulamalar:** Yükleyici dosyaları sayfası boş ve hata durumlarını ortalar; boş boyutlar “Zero kB” yerine “0 KB” olarak görünür.
- **İstatistik Çubuğu:** AI Kotaları öğesinin uyarı ve kritik kaydırıcıları artık öğenin renklerini değiştiriyor; önceden onları oynatmak hiçbir şey yapmıyordu.
- **İstatistik Çubuğu:** Bluetooth Pilleri öğesi paneliyle aynı renklenir: düşük pil eşiğinde ya da altında kırmızı, eşiğin 15 puan üstüne kadar turuncu.
- **İstatistik Çubuğu:** Bluetooth sayfasında düşük pil eşiğini değiştirmek Bluetooth Pilleri öğesini hemen yeniden renklendirir.
- **İstatistik Çubuğu:** Güç paneli pil halkasını öğenin pil eşikleriyle renklendirir; böylece halka ve öğe her şarj düzeyinde aynı şeyi söyler.
- **İstatistik Çubuğu:** Gruplu öğenin uyarı noktası artık Genel Bakış ve Sağlık öğesiyle aynı kararı verir.
- **İstatistik Çubuğu:** Gruplu öğenin uyarı noktası, Ayarlar › Bildirimler’de belirlenen uyarı eşiğinin altındaki düşük pili de gösterir.
- **Ağ:** Genel Bakış’taki, Ağ Trafiği sayfasındaki ve Sağlık ipucundaki ağ hızları ve aktarılan veri, İstatistik Çubuğu’nda seçilen boyut birimini kullanır.
- **Ağ:** Disk boyutları Finder’daki gibi ondalık kalır.
- **Ekranlar:** Menü çubuğundaki gece modu, Ekranlar sayfasıyla aynı bir saatlik duraklatmayı gündüz de sunar ve bitirmenin bir yolunu verir.
- **Ekranlar:** Menü çubuğundaki “Elle ayarlandı” notu, sayfadaki gibi yalnızca bir zamanlama çalışırken görünür.
- **Pano:** Menü çubuğunda, seçince yapıştırma kapalıyken tıklama “kopyala” der.
- **Pano:** Menü çubuğundaki görüntüler artık “düz metin” önermiyor.
- **Pano:** Menü çubuğu, Pano Geçmişi sayfasındaki gibi dosyalar için “Finder’da göster” ve bağlantı temizlemeyi ekler.
- **İstatistik Çubuğu:** Başlatıcı ve Olaylar öğeleri, izleme duraklatılmışken de bir sık kullanılan eklendiğinde ya da bir olay kaydedildiğinde güncellenir.
- **Uyanık Tut:** “Ekranı da açık tut”u değiştirmek artık süren oturumu hemen değiştiriyor; Güç sayfasında da menü çubuğunda da.
- **Uyanık Tut:** Güç sayfası ve menü çubuğu aynı süreleri sunuyor: 15 dk, 30 dk, 1, 2, 4 ve 8 saat ya da durdurulana kadar.
- **Uyanık Tut:** Açık bir menü çubuğu paneli, pencerede otomasyonun açılıp kapatılmasını izler.

## 1.2.0 — November 30, 2026

### Improved
- **Sistem İzleme:** Genel Bakış’ta tek bir bellek ve takas kartı var; bellek bileşenlerinin halka grafiğinin toplamı her zaman fiziksel belleğe eşittir.
- **Sistem İzleme:** Takas deposu kullanılan takas kadar dolar ve dolmaya yaklaştıkça önce turuncuya sonra kırmızıya döner.
- **Sistem İzleme:** Bellek kartı çekirdeğin bildirdiği bellek baskısını ve takas toplamını gösterir.
- **Sistem İzleme:** Bellek temizleme, onay ve tek bir yönetici isteminden sonra dosya önbelleğini temizler ve gerçekten boşaltılan önbelleği bildirir.
- **Sistem İzleme:** Bellek temizleme baskıya göre önerir; belleği uygulamalar tutuyorsa belleğe göre sıralanmış Görev Yöneticisi’ne yönlendirir.
- **Sistem İzleme:** İşlem Gücü sekmesi işlemciyi ve GPU’yu son bir dakika boyunca yumuşak eğriler olarak birlikte çizer.
- **Sistem İzleme:** Her çekirdeğin yükü, yük ortalamalarıyla birlikte ince bir sütun olarak görünür; verimlilik çekirdekleri yeşildir.
- **Sistem İzleme:** GPU halkalarla, yanında grafik geliştiricileri için bir Metal bellek ve sahne kartıyla gösterilir.
- **Görev Yöneticisi:** Bir uygulamanın süreçleri (bir tarayıcı ve yardımcıları gibi) toplamlarıyla tek satırda toplanır; bunu bir anahtar kapatır.
- **Görev Yöneticisi:** Liste varsayılan olarak en yoğun 60 satırı, gerisi için “Tümünü göster”i gösterir; arama her zaman tüm süreçleri kapsar.
- **Görev Yöneticisi:** Büyüme sütunu, bir sürecin belleğinin liste ilk gösterildiğinden bu yana ne kadar değiştiğini gösterir.
- **Görev Yöneticisi:** Listenin üstündeki şerit süreç ve iş parçacığı sayılarını, CPU ve bellek kullanımını, CPU’ya ve belleğe göre en yoğun süreci gösterir.
- **Görev Yöneticisi:** Satırlar daha kısa, uygulama simgelerini gösteriyor ve CPU ile bellek sayılarının arkasında bir çubuk var.
- **Görev Yöneticisi:** Ayrıntı paneli yalnızca bir süreç seçildiğinde açılır.
- **Menü çubuğu:** CPU paneli verimlilik çekirdeklerini yeşil, performans çekirdeklerini her zamanki renkte gösterir; Intel Mac’te tek renk görünür.
- **Görev Yöneticisi:** Süreç listesi artık “Sistem ve diğer süreçler” satırıyla bitiyor; böylece satırların toplamı başlıktaki toplama eşit olur.
- **Genel Bakış:** Uyanık Tut kutucuğu, Mac’i uyanık tutan diğer uygulamaları ve caffeinate gibi araçları adıyla söyler; Apple’ın kendi servisleri listelenmez.
- **Genel Bakış:** Kutucuklar, bitmeyen bir “…” ya da eski bir sonuç göstermek yerine bir şey başarısız olduğunda bunu söylüyor.
- **Genel Bakış:** Canlı izleme duraklatıldığında ya da ölçümler güncellenmeyi bıraktığında bir şerit bunu belirtir.
- **Genel Bakış:** Uygulamalar kutucuğu güncelleme bulunmadığında “Hepsi güncel” der.
- **Genel Bakış:** CPU ya da disk gibi yalnızca ölçüm gösteren bir kutucukta ölçüme tıklamak kendi sayfasını açar.
- **Genel Bakış:** Her kutucuk başlığının yanındaki ok her zaman görünür ve ipucu kutucuğun açtığı sayfanın adını söyler.
- **Genel Bakış:** Uyanık Tut, iki kez çalışan bir uygulamayı tek kez listeler.

### Changed
- **Sistem İzleme:** “Canlı · 2 sn” rozeti ve Sistem kartı kalktı, çünkü üstteki kutucuklar bu değerleri zaten gösteriyor.
- **Sistem İzleme:** Sayfanın artık üç sekmesi var: Genel, İşlem Gücü ve Görev Yöneticisi.
- **Sistem İzleme:** Görev Yöneticisi Araçlar’dan buraya taşındı; ⇧⌘T onu hâlâ açar.
- **Ayarlar:** Açılışta açılan sayfa tek bir Sistem İzleme sekmesi olabilir.
- **Ayarlar:** Sabit bir açılış sayfası her zaman ilk sekmesini açar; “Son açık sayfa” sekmeyi de geri getirmeye devam eder.
- **Genel Bakış:** CPU ve Bellek kutucukları, en son hangi sekme açıksa onu değil, eşleşen Sistem İzleme sekmesini açar.

### Fixed
- **Görev Yöneticisi:** Ada göre arama artık sistem diline bağlı değil ve ada göre sıralama büyük/küçük harfi yok sayar.
- **Görev Yöneticisi:** Sağ tık, menüsünü önceden seçili satır için değil imlecin altındaki satır için kurar.
- **Disk Temizleyici:** Tam Disk Erişimi zaten açıkken, okunamayan yerlerle ilgili not artık onu yeniden istemiyor.
- **Disk Temizleyici:** Not, macOS’un bu yerleri Spotlight dizini ve bazı sistem önbellekleri gibi her uygulamadan koruduğunu söylüyor.
- **Disk Temizleyici:** Bir simülatör çalışırken simülatör verilerini sıfırlamak, neyin kapatılması gerektiğini söyleyen açık bir mesajla durur.
- **Disk Temizleyici:** Tarama sürerken kaybolan bir dosya artık okunamayan bir yer olarak sayılmıyor.
- **Görev Yöneticisi:** Alt bilgi, CPU sütunu ipucu ve menü çubuğundaki en yoğun CPU listesi artık süreç CPU’sunun nasıl ölçüldüğünü söylüyor.
- **Görev Yöneticisi:** Varsayılan olarak %100 tüm Mac’tir; yani 16 çekirdekli bir Mac’te tek bir yoğun çekirdek yaklaşık %6 görünür.
- **Genel Bakış:** Sağlık rozeti menü çubuğundaki Sağlık öğesiyle aynı raporu kullanır; böylece ikisi aynı kararı verir.
- **Genel Bakış:** Sağlık rozetine tıklamak Sistem İzleme’yi açar.
- **Genel Bakış:** Disk çubuğu %10’un altında boş alanda turuncuya, %5’in altında kırmızıya döner.
- **Görev Yöneticisi:** Süreç CPU’su artık listenin kapalı kaldığı süreyi ortalamaya katmıyor ve yeniden açıldığında eski liste görünmüyor.
- **Genel Bakış:** Gizli dosyalar anahtarı MacPocket öne geldiğinde Finder’ın ayarını yeniden okur; böylece eski bir durum göstermiyor.
- **Genel Bakış:** Gizli dosyalar anahtarı, ayar kaydedilemediğinde ya da Finder yeniden başlatılamadığında sessizce geri dönmek yerine bunu söyler.
- **Genel Bakış:** Kutucuklar veri gelmeden önce ne demek istediklerini söyler, örneğin “0 çekirdek” yerine “Ölçülüyor…”.
- **Genel Bakış:** Temizlik kutucuğu taramasının ne kadar eski olduğunu gösterir, devre dışı düğmeler nedenini söyler.
- **Genel Bakış:** VoiceOver çubukları değerleriyle, Uyanık Tut düğmelerini de “∞” yerine süreleriyle okur.

### Security
- **Ayrıcalıklı yardımcı:** Bir sürüm derlemesinin yardımcısı, kendi imzası bir Apple ekibi taşımadığında hiçbir istemciye hizmet vermiyor.
- **Ayrıcalıklı yardımcı:** Yardımcı artık herhangi bir yerel sürecin sahiplenebileceği uygulama paket kimliğine tek başına güvenmiyor.

## 1.1.0 — November 30, 2026

### Features
- **Performans:** Yeni Performans sayfası CPU’yu, GPU’yu, belleği ve diski insanların karşılaştırabileceği standart birimlerle ölçer.
- **Performans:** CPU testleri EEMBC CoreMark (tek çekirdek ve tüm çekirdekler), LZFSE sıkıştırma ve SHA-256’dır.
- **Performans:** GPU testleri Metal üzerinden FP32/FP16 TFLOPS, GPU bant genişliği ve SGEMM ölçer.
- **Performans:** Bellek testleri STREAM bant genişliğini ve rastgele erişim gecikmesini ölçer.
- **Performans:** Disk testleri tek çalıştırmada dahili SSD’de ve seçtiğin harici sürücülerde CrystalDiskMark’ın SEQ1M/RND4K profillerini çalıştırır.
- **Performans:** Her sonuç doğrulanır, referans bir Mac’e göre MacPocket Puanı alır, geçmişe kaydedilir ve önceki çalıştırmalarla karşılaştırılır.
- **Performans:** Sonuçlar metin olarak kopyalanabilir ya da JSON olarak kaydedilebilir.
- **Performans:** Pille, Düşük Güç Modu’nda, ısınmışken ya da bellek baskısı altında yapılan çalıştırmalar işaretlenir, çünkü bu koşullar sayıları düşürür.
- **Performans:** Performans testi `macpocket-probe benchmark` olarak da kullanılabilir.
- **Performans:** Her sürücü nasıl bağlandığını gösterir: Apple dahili SSD, Thunderbolt 3/4/5 ya da USB (bağlantı hızıyla) ve kasanın adı.
- **Performans:** Her sürücü anlaştığı PCIe bağlantısını, sürücünün ve kasasının desteklediği bağlantıyla ve kuramsal üst sınırla birlikte gösterir.
- **Performans:** Eski bir kasada PCIe 3.0’da çalışan bir PCIe 4.0 SSD gibi bir darboğaz açıklanır.
- **Performans:** Sonuçlar, bir sürücünün bağlantının ne kadarına ulaştığını gösterir.
- **Performans:** Sürücü bağlantı ayrıntıları `macpocket-probe disk-connection` olarak da kullanılabilir.
- **Performans:** Stres testi CPU’yu, GPU’yu ve belleği 1 ile 60 dakika arasında canlı hızlar, sıcaklık, fan ve güçle birlikte yükler.
- **Performans:** Stres testi performansın ne kadar kararlı kaldığını bildirir ve ayrılan belleği hatalı okumalara karşı denetler.
- **Performans:** Stres testi kritik ısıda, bellek baskısında ya da düşük pilde kendiliğinden durur.
- **Performans:** Stres testi `macpocket-probe stress` olarak da kullanılabilir.
- **Disk Yöneticisi:** Yeni sayfa her disk işini üç sekmede bir araya getirir: Genel Bakış, Disk Temizleyici ve Alan Haritası.
- **Disk Yöneticisi:** Temizlik ve Disk Analizi sayfalarının ve disk araçlarının yerini alır.
- **Disk Yöneticisi:** Kaydedilmiş açılış sayfaları, Kısayollar, menü çubuğu bağlantıları ve komut çubuğu girdileri eşleşen sekmeyi açar.
- **Disk Yöneticisi:** Genel Bakış her sürücüyü boş alan, bağlantı, bağlantı darboğazı, SSD sağlığı ve sıcaklıkla tek bir kartta gösterir.
- **Disk Yöneticisi:** Genel Bakış bağlı olmayan bölümleri bağlar, sürücüleri güvenle çıkarır ve bir sürücüyü meşgul tutan uygulamaları listeler.
- **Disk Yöneticisi:** Alan dökümü sistem, anlık görüntü ve temizlenebilir alanı ayrı gösterir; her kategori temizleyicide ya da haritada açılır.
- **Disk Temizleyici:** Önbellekleri, günlükleri, simülatörleri, yedekleri, derleme klasörlerini ve dahasını tek tek ölçerek macOS’un Sistem Verisi’ni açıklar.
- **Disk Temizleyici:** Her öğenin bir güvenlik düzeyi, kaldırmanın neye mal olduğu ve çalıştırdığı komutların tam hâli görünür.
- **Disk Temizleyici:** Tek bir düğme şu anda kaldırılması güvenli olanı temizler.
- **Disk Temizleyici:** Uygulaması açık olan ya da parola gerektiren satırlar atlanır ve nedeni gösterilir.
- **Disk Temizleyici:** Son sonuçlar açılışlar arasında saklanır; böylece sekme taramadan anında açılır.
- **Disk Temizleyici:** Otomatik temizlik ve Kısayollar yalnızca bilinen güvenli öğelere dokunur, asla parola istemez ve uygulama başına önbellekleri kapsamaz.
- **Alan Haritası:** Bir klasörün ya da sürücünün tek taraması bir ağaç haritasını, büyük, eski ve kopya dosya listelerini ve bir klasör görünümünü besler.
- **Alan Haritası:** Seçim bu görünümlerin hepsinde ortaktır.
- **Alan Haritası:** Tıklamak bir kutucuğu seçer; çift tıklamak bir klasörü açar ya da bir dosyayı Hızlı Bakış ile önizler.
- **Alan Haritası:** Kopyalar içeriğe göre karşılaştırılır ve her zaman bir kopya korunur.
- **Alan Haritası:** `.git` ya da `node_modules` gibi geliştirici klasörlerindeki dosyalar asla kopya olarak önerilmez.

### Improved
- **Disk Yöneticisi:** Her sekme tek bir tarama durumu satırını, tek bir boş durumu ve tarama düğmesi için tek bir yeri paylaşır.
- **Disk Yöneticisi:** ⌘R yeniden tarar, Esc durdurur ve yerleşim 960 noktalık bir pencereye sığar.
- **Disk Yöneticisi:** Harita, listeler ve rozetler VoiceOver ve klavyeyle kullanılabilir; büyük haritalar üzerinde gezinirken akıcı kalır.

### Fixed
- **Disk Yöneticisi:** SSD sağlığı ilk ölçümden sonra görünür kalır.

### Removed
- **Araçlar:** Artık Alan Haritası’nın kapsadığı Benzer Görseller ve Dosyalar kategorisi.

### Security
- **Disk Yöneticisi:** O ayar açıksa Disk Temizleyici’den ya da Alan Haritası’ndan silmek Touch ID ya da parola ister.
- **Disk Yöneticisi:** Bir silme planı çalışmadan hemen önce yeniden denetlenir; taramadan bu yana değişen bir öğe yerinde bırakılır.
- **Disk Yöneticisi:** Çöp Sepeti’ni boşaltan bir plan, Çöp Sepeti’ne Taşı kipinde bile kalıcı olduğunu söyler.

## 1.0.1 — November 27, 2026

### Features
- **SSH Yöneticisi:** Hostları ve anahtarları başka bir Mac’ten tek adımda, kopyalanmış bir `~/.ssh` klasöründen ya da bir config dosyasından içe aktar.
- **SSH Yöneticisi:** Bir şey değişmeden önce bir inceleme sayfası yeni hostları, anahtarları ve uyarıları listeler.
- **SSH Yöneticisi:** İçe aktarılan anahtarlar yalnızca sahibine açık izinler alır; var olan bir dosyanın üzerine asla yazılmaz.
- **SSH Yöneticisi:** “Sistem ssh’ında Etkinleştir”, iCloud Drive gibi başka yerde tutulan bir config’i Terminal, VS Code Remote-SSH ve git için kullanılır kılar.
- **SSH Yöneticisi:** Bir inceleme sayfası önce `~/.ssh/config` dosyasındaki değişikliğin tam hâlini gösterir; değişen dosyalar yedeklenir.

### Improved
- **SSH Yöneticisi:** Başıboş bir karakter gibi ssh’in okuyamadığı satırlar, kaydetmeden önce satır numarasıyla bir uyarı gösteriyor.
- **SSH Yöneticisi:** iCloud Drive’da duran ve henüz indirilmemiş bir config, yeni boş bir dosya olarak önerilmek yerine artık indiriliyor.
- **SSH Yöneticisi:** Şerit ve araç çubuğu düğmeleri doğal genişliklerini korur; böylece etiketler dar pencerelerde artık sıkışmıyor.

### Fixed
- **Dil:** İlk açılış, her zaman Türkçe açılmak yerine macOS dil sırasını izler.
- **Dil:** Ne İngilizce ne Türkçe olan bir sistem dili İngilizceye döner.
- **Yükleyici:** Disk görüntüsü penceresi macOS 27’de görselinin tamamını yeniden gösteriyor; simge etiketleri artık kart kenarlarına çarpmıyor.
- **Yükleyici:** Disk görüntüsündeki yönergeler önce İngilizce, altında Türkçe yer alıyor.

### Security
- **SSH Yöneticisi:** Bir özel anahtar başka kullanıcılar tarafından okunabildiğinde hostlar uyarır ve tek tıkla izin düzeltmesi önerir.
- **SSH Yöneticisi:** Bir özel anahtar bulutla eşzamanlanan bir klasörde durduğunda hostlar uyarır.

## 1.0.0 — November 27, 2026

İlk herkese açık sürüm. MacPocket artık MIT Lisansı altında açık kaynak.

### Features
- **Proje:** Kaynak kodu, katkı rehberi, güvenlik politikası ve mimari belgeleri herkese açık.

### Improved
- **Ağ Hızı:** Test artık süresi boyunca çalışan iş parçacıklarını meşgul etmiyor.

### Changed
- **Ana pencere:** Pencere, Genel Bakış’ı yeniden boyutlandırmadan dört sütunda gösteren bir boyutta açılır.
- **Hava Durumu:** Visual Crossing, MET Norway ve Open-Meteo anahtar gerektirmeden tahmin sunar.
- **Hava Durumu:** WeatherAPI.com, Pirate Weather, OpenWeather ve Tomorrow.io kendi ücretsiz API anahtarınla çalışır.
- **Hava Durumu:** Kaldırılan kaynağın kaydedilmiş seçimi Visual Crossing’e döner.

### Fixed
- **Fan kontrolü:** Sıcaklık sensörü beş saniye boyunca okunamazsa fanlar macOS’a geri bırakılır.
- **Fan kontrolü:** Başarısız olan bir fan bırakma işlemi unutulmak yerine her saniye yeniden denenir.
- **Port Yöneticisi:** Takılan bir `lsof` artık sayfayı kilitlemek yerine 15 saniye sonra zaman aşımına uğruyor.
- **Komutlar:** Aynı anda zaman aşımına uğrayan çok sayıda komut artık birbirini geciktirmiyor.
- **Komutlar:** Arka planda bir süreç bırakan bir komut artık çıktısını hemen döndürüyor.
- **Temizlik:** Yönetici yetkisiyle silme zaman aşımına uğradığında ya da iptal edildiğinde, sonuç gerçekten silineni listeler.

### Removed
- **Hava Durumu:** Önceki üçüncü taraf hava durumu bağlantısı.

### Security
- **AI Kullanımı:** Adlandırılmış kanal olan ya da 256 KiB’den büyük Codex oturum açma dosyaları reddedilir.
- **AI Kullanımı:** Sonlandırma isteğini yok sayan bir oturum açma komutu iki saniye sonra zorla kapatılır.
- **Fan yardımcısı:** Yardımcı, istemcisini yalnızca adıyla tanımlayabildiğinde bir hata kaydı yazılır.
- **Temizlik:** Yönetici yetkisiyle silme; sistem klasörlerini, ana klasörü ve onun Library klasörünü her zaman reddeder.

## 0.5.1 — November 23, 2026

### Changed
- **Sürüm:** 0.5.0’daki tüm değişiklikler ilk kez bu sürümle geliyor; aşağıdaki 0.5.0 notlarına bak.

### Fixed
- **Genel Bakış:** Genel Bakış › Hızlı Ayarlar’da satır adları iki kez gösteriliyordu.
- **Komut Çubuğu:** Erişilebilirlik Klavyesi’nden, Anahtar Denetimi’nden ya da betiklerden gelen Return ve Esc artık komutu çalıştırıp paneli kapatıyor.

## 0.5.0 — November 23, 2026

### Features
- **Liquid Glass:** Ayarlar › Görünüm › Malzeme altındaki yeni ayar sekmeleri, arama alanlarını, düğmeleri ve panelleri Liquid Glass ile çizer.
- **Liquid Glass:** Ayar kapalıyken MacPocket’in kendi denetimleri opak, düz yüzeyler kullanır.
- **SSH Yöneticisi:** SSH Yöneticisi de Liquid Glass ayarını izler.
- **Bağlantı Tanılama:** Ağ Yönetimi’nin yeni ilk sekmesi modemi, interneti ve DNS’i ayrı ayrı ölçer.
- **Bağlantı Tanılama:** Hatalı halka önerilen eylemle işaretlenir; ping yalnızca düğmeye bastığında çalışır.
- **İnternet kesintileri:** MacPocket açıkken 5 saniye ya da daha uzun bağlantı kopmaları kaydedilir.
- **İnternet kesintileri:** İsteğe bağlı bildirimler bağlantı koptuğunda ve geri geldiğinde haber verir.
- **Kenar çubuğu araması:** Tüm sayfalarda, araçlarda ve ağ sekmelerinde Türkçe karakterleri yok sayan arama; ⌥⌘F ile kullanılabilir.
- **Son açık sayfa:** Ayarlar › Genel › Açılışta açılacak sayfa altında “Son açık sayfa” seçeneği. Araç ve ağ sekmesi de hatırlanır.
- **Kısayollar ve Spotlight:** “MacPocket Sayfası Aç” ve “Bağlantıyı Tanıla” eylemleri.
- **Yardım menüsü:** Boş “Yardım kullanılamıyor” öğesinin yerini MacPocket Yardımı, Değişiklik Günlüğü ve Sorun Bildir aldı.
- **Ağ Yönetimi:** Ağ araçları artık kenar çubuğunda sekmeli tek bir sayfa olarak görünür.
- **Ağ Yönetimi:** Yalnızca seçili sekmenin aracı çalışır.
- **İstatistik Çubuğu:** Gruplu yerleşimde her modül ayrıca kendi menü çubuğu öğesini de alabilir.
- **Fan kontrolü:** Uygulama güncellendiğinde yardımcı kendini yeniden başlatır ve elle ayarlanan fan hızları yeniden gönderilir.

### Improved
- **Fan kontrolü:** Kart “okunuyor”, “okunamadı” ve “fan yok” durumlarını ayırır; istekler 10 saniye sonra vazgeçer.
- **Fan kontrolü:** Yardımcının kaydı bozulduysa “Yardımcıyı Yeniden Kur” önerilir.
- **Erişilebilirlik:** Yalnızca simgeden oluşan düğmelerin ve menülerin VoiceOver adları var.
- **Erişilebilirlik:** Tıklanarak seçilen satırların klavye ve VoiceOver eylemleri de var.
- **Erişilebilirlik:** Temizlik onay kutuları ve Yerel Ağ aygıt satırları klavyeyle odaklanabilir, Boşluk ya da Return ile seçilebilir.
- **Erişilebilirlik:** 54 sayfalık bir taramada uygulamada adsız etkileşimli öğe kalmadığı görüldü.
- **Bağlantı Tanılama:** Ping üç yanıtın ortancasını kullanır; tek bir geciken yanıt artık hızlı bir bağlantıyı “yavaş” göstermiyor.
- **Menü Çubuğu Düzenleyici ve SSH:** Düz metin alanları diğer sayfalardaki arama alanlarıyla uyumlu.
- **Sayfa düzeni:** İkincil düğmeler artık birincil gibi görünmüyor.
- **Sayfa düzeni:** Anahtarların tek bir boyutu var ve ayar satırlarının sonunda duruyorlar.
- **Sayfa düzeni:** Ayar formları başlığın altında hizalanıyor; geniş kartlar sayfa genişliğini kaplıyor.
- **Genel Bakış:** Kutucuklar büyüyen bir üzerine gelme efekti yerine modül renginde bir vurgu kullanır. Hızlı İşlemler ve Ekran Görüntüsü de aynı stili kullanır.
- **SSH Yöneticisi:** SSH Yöneticisi diğer sayfalarla aynı simge kutusunu kullanır.

### Changed
- **Sayfa düzeni:** Her sayfa artık aynı sırayı izliyor: başlık, özet, tam genişlikte bölüm sekmeleri, ardından içerik.
- **Görünüm:** Yeni kurulumlar tek renkli simgelerle başlar.
- **Uygulamalar:** Uygulama Kalıntıları artık Uygulamalar sayfasının üçüncü sekmesi (aramadan ve Komut Çubuğu’ndan da ulaşılabilir).
- **Uygulamalar:** macOS ile gelen ve silinemeyen uygulamalar artık listelenmiyor.
- **Uygulamalar:** App Store’dan kurulan ya da ayrıca indirilen Xcode gibi Apple uygulamaları artık kaldırılabiliyor.
- **Liquid Glass:** Kenar çubuğu, araç çubuğu ve menüler her zaman macOS tarafından camla çizilir.
- **Araçlar:** Pratik Araçlar kenar çubuğundan kaldırıldı ve yeni bir simgeyle Araçlar içinde açılıyor.
- **Çeviriler:** Kaldırılan özelliklerden kalan, kullanılmayan 391 İngilizce çeviri silindi.

### Fixed
- **Fan kontrolü:** Yardımcı servise ulaşılamadığında uygulama çöküyordu.
- **MAC taraması:** MAC taraması sırasında yardımcıya ulaşılamadığında uygulama çöküyordu.
- **Port Yöneticisi:** Birden çok bağlantı noktası kullanan süreçlerin numaraları, alt alta dizilmiş karakterler olarak görünüyordu.
- **Ekran Parlaklığı:** Dar bir pencerede kartlar sayfadan taşıyordu.
- **Arayüz:** İngilizcede “Save” düğmeleri “Record” olarak görünüyordu.
- **Arayüz:** macOS 27’de kullanımdan kaldırılan arayüz API’leri güncellendi.
- **Uygulamalar:** macOS bir uygulamanın silinmesini reddettiğinde, uygulama artık yönetici parolasıyla kalıcı olarak silinebiliyor.
- **Uygulamalar:** Kaldırma, ağır uygulamaların kapanması için 15 saniye bekler.
- **Disk Röntgeni:** Sayfaya dönmek artık birkaç ziyaretten sonra uygulamayı donduran yeni bir tam disk taraması başlatmıyor.
- **Disk Röntgeni:** Sonuçlar ziyaretler arasında korunuyor ve son tarama zamanı gösteriliyor.

### Removed
- **Araçlar:** Güncelleme Merkezi ve Çalışma Alanları, kaydedilmiş yerleşimleri ve depo bağlantılarıyla birlikte kaldırıldı.
- **Araçlar:** Ekran Süresi, Makrolar, Metin Kısayolları, Odak Oturumu, macOS Araçları, Destek Raporu ve Gizlilik Denetimi kaldırıldı.
- **Araçlar:** Odak modülü menü çubuğundan kalktı; kaldırılan araçların kaydedilmiş verilerine dokunulmaz.
- **Kenar çubuğu:** Logo ve slogan kenar çubuğundan kaldırıldı.
- **Güç Merkezi:** Enerji Ayarları ve Güç Raporları düğmeleri başlıktan kalktı; Ayarlar sekmesinde ve Sistem Raporları’nda duruyorlar.
- **İstatistik Çubuğu:** Önizlemedeki 1×/1.5×/2× seçicisi kaldırıldı.

## 0.4.0 — November 19, 2026

### Features
- **Menü çubuğu simgeleri:** Yeni “Simge ve değer” stili.
- **Menü çubuğu açılır paneli:** Özet sekmesi (sağlık puanı, CPU/bellek/disk/ağ kutucukları, son olaylar) varsayılan ilk sekme.
- **Menü çubuğu açılır paneli:** Pano geçmişi açıkken görünen Pano sekmesi arama, tür süzgeci, öndeki uygulamaya tıklayarak yapıştırma ve sabitleme sunar.
- **Menü çubuğu açılır paneli:** Sağlık sekmesi “Mac’im neden yavaş?” sorusunu yük, bellek, takas, ısı ve disk üzerinden, her biri için tek tıklık çözümle yanıtlar.
- **Menü çubuğu açılır paneli:** Olaylar sekmesi uyku/uyanma, ağ kopmaları, ısınma, bellek baskısı ve disk bağlama/çıkarma olaylarını listeler.
- **Menü çubuğu açılır paneli:** Başlatıcı sekmesi sık kullanılan uygulamaları, klasörleri, dosyaları ve bağlantıları tutar.
- **Menü çubuğu açılır paneli:** Disk sekmesi, diskin ne zaman dolacağını son haftanın eğilimine göre tahmin eder.
- **Menü çubuğu açılır paneli:** Süreç listeleri sağ tık menüsünden Çık, Zorla Çık ve Finder’da Göster sunar.

### Improved
- **Menü çubuğu simgeleri:** Çizimler ekranın piksel ızgarasına oturur; böylece Retina olmayan ekranlarda da keskin kalır.
- **Menü çubuğu simgeleri:** Değerler menü çubuğu saatinin yazı tipini kullanır; küçük metinler en az 10 pt.
- **Menü çubuğu simgeleri:** Uyarı ve vurgu renkleri yalnızca değeri ve grafiği boyar; simge ve etiket menü çubuğunun rengini korur.
- **Menü çubuğu simgeleri:** Dikkat noktası artık öğenin genişliğini değiştirmiyor; gruplu simgeler yeniden çizildi.
- **Menü çubuğu açılır paneli:** İçerik anında değişir; seçili sekme vurgu rengiyle öne çıkar.
- **Menü çubuğu açılır paneli:** Sekme çubuğu sığmadığında kaydırılır.
- **Menü çubuğu açılır paneli:** Açık ve koyu görünümde macOS Ayarları’ndaki gibi temiz bir arka plan ve kartlar kullanır.
- **Menü çubuğu açılır paneli:** Metinler yalnızca macOS yazı stillerini kullanır, en az 10 pt.
- **Performans:** Ana pencere kapalıyken son sayfası artık arka planda çizilmiyor.
- **Performans:** Süreç yolları, çalışan uygulamalar ve sıcaklık sensörleri çok daha seyrek okunuyor.
- **Performans:** Menü çubuğu, pencere kapalıyken %2,0 yerine %0,5, açılır panel açıkken %3,1 yerine %1,4 CPU kullanıyor.

### Changed
- **Menü çubuğu açılır paneli:** Açılır panel, sekmeler değiştiğinde zıplamayan sabit boyutlu bir pencere.
- **Menü çubuğu açılır paneli:** Yeni kurulumlar Özet, CPU, Bellek, Ağ ve (pano geçmişi açıksa) Pano ile başlar. Mevcut seçimler korunur.

### Fixed
- **Temizlik:** Sayfanın halka animasyonu, sayfa boşken de çalışmaya devam ediyor ve %25 CPU kullanıyordu (şimdi %0,5).
- **Pano:** Tıklayarak yapıştırma hedef uygulamaya ulaşmıyordu.
- **Pano:** Saat birkaç saniye geri alındığında kaydedilmiş geçmiş siliniyordu.

### Removed
- **Menü çubuğu açılır paneli:** “Gelişmiş” anahtarı kaldırıldı. Her sekme tüm ayrıntıyı gösterir.

## 0.3.0 — November 14, 2026

### Features
- **Disk Röntgeni:** Yeni bir araç “Sistem Verisi”ni öğe öğe ayrıştırır.
- **Disk Röntgeni:** Xcode’u, simülatörleri, paket yöneticilerini, araç zincirlerini, AI modellerini, günlükleri, Docker’ı, sanal makineleri, iOS yedeklerini ve önbellekleri ölçer.
- **Disk Röntgeni:** Proje derleme klasörlerini ve açıklanamayan büyük klasörleri, sahibi olan uygulamayla birlikte bulur.
- **Disk Röntgeni:** Her öğe Güvenli, İncele ya da Elle olarak sınıflandırılır.
- **Disk Röntgeni:** Silmeden önce yapılacak işlemlerin tam hâli gösterilir ve kopyalanabilir.
- **Disk Röntgeni:** “X GB boşalt” bu miktar için en az endişe verici seçimi yapar.
- **Disk Röntgeni:** Geçmiş, eğilimler, büyüme uyarıları ve silindikten sonra geri gelen öğeler bu Mac’te tutulur.
- **Disk Röntgeni:** “Silmek yerine küçült” şeffaf APFS sıkıştırmasını kullanır; doğrulanmış arşivleme ve geri yükleme de var.
- **Disk Röntgeni:** Küçük ve orta boy widget’lar, bir menü çubuğu öğesi ve boyutu alan ya da güvenli öğeleri temizleyen Kısayollar eylemleri.
- **Disk Röntgeni:** İsteğe bağlı harici disk projeleri, çıkışta simülatörleri kapatma ve bir bildirimden sayfayı açma.
- **Disk Röntgeni:** İsteğe bağlı günlük tarama, az alan uyarısı, haftalık özet ve haftalık güvenli otomatik temizlik.
- **Disk Röntgeni:** Komut satırına `macpocket-probe system-data [--json | free <GB> | clean [--apply]]` eklendi.
- **Uyanık Tut:** Yeni bir ayar, Mac uyanık kalırken boşta ekranı kapatır (1–30 dk).
- **Uyanık Tut:** Koşullu uyanık tutmanın süre listesine “7 gün (en uzun)” eklendi.
- **Uygulamalar:** Tek bir “Tamamen Kaldır” düğmesi, tek onayla uygulamayı ve kullanıcı verileri dahil tüm dosyalarını kalıcı olarak siler.
- **Uygulamalar:** Uygulama kapandıktan sonra plan yeniden taranır; kapanırken yazılan dosyalar da silinir.
- **Uygulamalar:** Sistem dosyaları ve root’a ait öğeler için tek bir yönetici parolası yeter.
- **Uygulamalar:** Kaldırma planı Group Containers, Application Scripts, çerezler, ByHost tercihleri ve LaunchAgents’ı da bulur.
- **Uygulamalar:** /Library altındaki yardımcıları ve servisleri, uygulama adıyla eşleşen Application Support klasörlerini de bulur.

### Improved
- **Disk Röntgeni:** “Küçült” artık dosya dosya çalışıyor, klasör içindeki sabit bağlantıları korur ve her kopyayı doğrular.
- **Disk Röntgeni:** Küçültme yalnızca en büyük dosya kadar boş alan ister.
- **Disk Röntgeni:** Klasörde cargo ya da xcodebuild gibi bir derleme aracı çalışırken küçültme reddedilir.
- **Disk Röntgeni:** Tasarruf önceden gerçek bir örnekten tahmin edilir; 188 GB’lık bir Rust `target` klasörü 63,8 GB’a küçüldü.

### Changed
- **Silme:** Temizlik, Space Lens, Dosya Araçları, Uygulama Kalıntıları ve Kaldırma artık varsayılan olarak kalıcı siliyor; alan hemen boşalıyor.
- **Silme:** Her ekrandaki “Silme kipi” menüsünden bunun yerine Çöp Sepeti’ne taşımayı seçebilirsin.
- **Silme:** Çöp Sepeti yine ayrı bir onayla boşaltılır.

### Security
- **Tam Disk Erişimi:** Temizlik, Disk Analizi, Kaldırma ve Kalıntılar ekranları izin eksikken bir uyarı kartı gösterir.
- **Tam Disk Erişimi:** Kart Sistem Ayarları’nı ve sürükle-bırak kartını açar, izin verildikten sonra yeniden başlatmayı önerir.
- **Tam Disk Erişimi:** Kurulum sihirbazı bu kullanımları açıklar.

## 0.2.0 — November 11, 2026

### Features
- **İstatistik Çubuğu:** Menü çubuğunun açık ve koyu canlı önizlemesini sunan, 1×–2× yakınlaştırılabilen yeni bir sayfa.
- **İstatistik Çubuğu:** Modüller sürükleyerek sıralanır; her modülün kendi seçenekleri vardır.
- **İstatistik Çubuğu:** Seçenekler arasında gerçek çizimli bir stil galerisi, grafik türü ve genişliği, yazı boyutu, etiket konumu ve hizası var.
- **İstatistik Çubuğu:** Sabit bir vurgu rengi ve bağımsız sıralanan bir eşik düzenleyici de var.
- **İstatistik Çubuğu:** Yeni stiller: yatay çubuk ve halka; gruplu simge için üç çubuk ve canlı grafik.
- **Saat:** Dünya saatleri olan yeni bir modül (açılır panelde şehir listesi).
- **Menü çubuğu değerleri:** CPU yük ortalaması, takas kullanımı ve güç tüketimi (W).
- **Görünüm:** Ayarlar › Görünüm’de MacPocket ve Midnight’tan Nord, Dracula ve Graphite’a kadar on yedi renk teması.
- **Görünüm:** Her temanın kontrastı bir testle doğrulanır.

### Improved
- **İstatistik Çubuğu:** Açılır panel artık opak, tema renklerini alıyor ve sistemin açık/koyu görünümünü izliyor.
- **İstatistik Çubuğu:** Üst üste etiket/değer ve iki satırlı değerler dikeyde ortalanır ve aynı kenara hizalanır.
- **SSH Yöneticisi:** Simge yeniden çizildi.

### Changed
- **İstatistik Çubuğu:** Menü çubuğu ayarları Ayarlar’dan ana pencereye taşındı.

### Fixed
- **Hava Durumu:** Konum adı iki kez yazılıyordu (“Ankara Ankara, Türkiye”).
- **İstatistik Çubuğu:** Uyarı eşiği kritik eşiği geçebiliyordu.
- **İstatistik Çubuğu:** Gruplu açılır panel, devre dışı modülleri de sekme olarak gösteriyordu.
- **Ayarlar:** Açılır menü seçicileri vurgu renginde okunmuyordu.
- **Gezinme:** 9’dan fazla sayfa eklendiğinde ⌘ kısayol döngüsü çöküyordu.
- **İstatistik Çubuğu:** Menü çubuğu listesindeki bir satır, VoiceOver/erişilebilirlik altında modülü seçmek yerine açıp kapatıyordu.

## 0.1.7 — November 11, 2026

### Features
- **Uyanık Tut:** Yeni bir menü çubuğu modülü, açıkken dolu bir fincan ve kalan süreyi gösterir.
- **Uyanık Tut:** Panelinde hazır süreler, ekranı açık tutma ve otomasyon durumu var.
- **Odak:** Yeni bir menü çubuğu modülü kalan süreyi ve ilerlemeyi gösterir.
- **Odak:** Panelinde süre seçimi, başlatma/bitirme, bugünün süresi ve seri var.
- **Bluetooth pilleri:** Pili ilk bitecek aksesuarı eşiğe göre renklendirerek gösteren yeni bir menü çubuğu modülü.
- **Parlaklık ve gece modu:** Yeni bir menü çubuğu modülü ana ekran parlaklığını gösterir.
- **Parlaklık ve gece modu:** Panelinde her harici ekran için bir kaydırıcı, gece modu durumu, gün doğumu/gün batımı ve duraklatma var.
- **Parlaklık ve gece modu:** Dört yeni modülün hepsi Ayarlar › Menü Çubuğu’ndan etkinleştirilir ve her yerleşimde kendi öğesi olarak görünür.
- **Hava Durumu:** Bir saat kartına tıklamak ayrı bir ayrıntı sayfası açar.
- **Hava Durumu:** Kaynak sağladığında yağışı, hissedilen sıcaklığı, nemi, rüzgârı, basıncı, bulutluluğu, görüş mesafesini, UV’yi ve çiğ noktasını gösterir.
- **Hava Durumu:** Eksik alanlar sıfırla doldurulmaz, boş bırakılır.
- **Hava Durumu:** Panelde büyük bir sıcaklık, nem-rüzgâr-basınç satırı, kaydırılabilir saatlik tahmin ve günlük sıcaklık çubukları var.
- **Hava Durumu:** Konum ve kaynak ayarları ayrı bir görünüme taşındı.
- **Hava Durumu:** Boş konum, yükleniyor, hatalar, eksik anahtar ve ayrıntılı tahminin olmaması için ayrı durumlar var.
- **Hava Durumu:** Kaynaklar ücretsiz 11 seçenek arasından seçilebilir; menü çubuğu yalnızca seçili kaynağı sorgular.
- **Hava Durumu:** Visual Crossing, MET Norway ve Open-Meteo anahtar gerektirmez; ECMWF IFS/AIFS Single, GFS ve ICON ayrı model seçenekleridir.
- **Hava Durumu:** WeatherAPI.com, Pirate Weather, OpenWeather’ın ücretsiz uç noktaları ve Tomorrow.io kişisel bir API anahtarıyla çalışır.
- **Hava Durumu:** Kota ve erişim hataları gösterilir; her sağlayıcı için bir kapsam bağlantısı var.
- **Hava Durumu:** Mevcut kullanıcıların iStat bağlantısı ilk seçim değişikliğine kadar korunur.
- **Kaldırma:** Plan uygulamayı, önbellekleri/günlükleri ve kullanıcı verilerini ayrı gruplarda gösterir.
- **Kaldırma:** Gruplar topluca seçilebilir, öğeler Finder’da gösterilebilir ve bir seçim özeti görünür kalır.
- **Kaldırma:** Kullanıcı verileri varsayılan olarak seçili değildir.

### Improved
- **Alt+Tab paneli:** 24 pencereyle panel 383–443 ms yerine 5–7 ms’de kapanır.
- **Alt+Tab paneli:** Seçim animasyonu yalnızca tek bir çerçeveyi kaydırır; kart içerikleri animasyonsuz değişir.
- **Arayüz güncellemeleri:** Güç, Temizlik, Uygulamalar, Yerel Ağ, Hava Durumu, Ekran Süresi ve Ses Mikseri ekranları yalnızca gösterdikleri bir değer değişince yenilenir.
- **AI kota görünümü:** Oturum ve haftalık yüzdeler daha büyük ve yan yana; modele özgü sınırlar tam genişlikte gösterilir.
- **AI kota görünümü:** Yinelenen hesap yüzdesi kaldırıldı.
- **AI kota görünümü:** Düşük/dolu kota uyarıları ve açık sıfırlanma saatleri eklendi.
- **AI kota görünümü:** Menü paneli aynı anda daha çok hesap gösterir; açık temada metin ve çubuk kontrastı güçlendirildi.
- **Pano geçmişi:** Diske kayıt bir arka plan kuyruğuna taşındı; kayıt sırasında yapılan değişiklikler kaybolmaz.
- **Pano geçmişi:** Son kayıt çıkışta korunur; başarısız bir kayıt yeniden denenebilir.
- **Pano geçmişi:** Diskte saklama tercihi pano yakalama kapalıyken de uygulanır.
- **Pano geçmişi:** Henüz yüklenmemiş geçmiş hiçbir zaman boş bir listeyle üzerine yazılmaz.
- **Pano geçmişi:** Diskte saklama yeniden açıldığında bellekteki geçmiş ve görüntüler kaydedilir.
- **Pano geçmişi:** Her şeyi silmek boş bir arşivi yeniden oluşturmaz.
- **Pano araması:** Araç sayfası ve hızlı panel, geçmiş değiştikçe arka planda hazırlanan ortak bir dizinde arar.
- **Pano araması:** Yazarken arama 120 ms bekler; bir arama beklerken Enter eski sonucu yapıştırmaz.
- **Pano araması:** Türkçe harf eşleştirmesi, kaynak uygulama, tür süzgeci ve önce sabitlenenler sıralaması korunur.
- **Pano araması:** Boş bir arama listeyi beklemeden gösterir.
- **Ekran Süresi:** Kartlar ve grafikler, aynı uygulama sürelerini yeniden toplamak yerine tek bir gün/saat özetini paylaşır.
- **Pano listesi:** Uzun metnin başlığı, tüm metni bölmeden ilk boş olmayan satırdan alınır; 200 karakterlik önizleme korunur.
- **Uygulama Kalıntıları:** Eşleştirme, her aday için kurulu tüm uygulamaları dolaşmak yerine tam adı ve uygulama kimliklerini kullanır.
- **Uygulama Kalıntıları:** Aynı geliştirici uyarısı korunur; aynı önekli farklı uygulamalar gizlenmez.
- **USB Çıkarma:** Sayfa, her üç saniyede bir `diskutil` çalıştırmak yerine disk değişikliği bildirimleriyle yenilenir.
- **USB Çıkarma:** Bildirimler kullanılamazsa önceki tarama yedek olarak kullanılır; yeniden takılan bir diskin eski seçimi korunmaz.
- **Fan paneli:** Sıcaklık yalnızca sıcaklığa bağlı profiller için ve arayüz iş parçacığı dışında okunur.
- **Fan paneli:** Otomatik profile dönünce fanlar sisteme bırakılır ve döngü durur.
- **GPU ölçümü:** Her okuma, sürücünün tüm tablosu yerine yalnızca performans istatistiklerini, modeli ve çekirdek sayısını alır.
- **Menü çubuğu geçmişi:** Her ölçüm artık iki yerine tek bir güncelleme yayımlar.
- **Hava Durumu:** Yeniden deneme düğmesi saniyede bir denetim yerine tek bir zamanlayıcıyla bekler.
- **Süreç taraması:** Görev Yöneticisi gizliyken, küçültülmüşken ya da tamamen örtülüyken otomatik süreç okumaları durur.
- **Süreç taraması:** Pencere geri gelince liste hemen yenilenir; süreç verisi kullanmayan sayfalar artık tarama yapmaz.
- **Süreç taraması:** Açık menü çubuğu süreç paneli ile istenen rapor ve port okumaları çalışmaya devam eder.
- **Canlı grafikler:** Küçük grafikler, her örnek için ayrı bir öğe yerine tek bir Canvas üzerinde çizilir.
- **Canlı grafikler:** Yumuşak eğriler, renkli dolgu, negatif Wi-Fi ölçeği ve otomatik üst sınır korunur; geçersiz değerler atlanır.
- **Menü çubuğu paneli:** Başka bir MacPocket simgesine tıklamak, paneli kapatıp açmak yerine açık panelin içeriğini değiştirir.
- **Menü çubuğu paneli:** Yerel açılış, kapanış ve boyut animasyonları korunur; Hareketi Azalt tercihine uyulur.
- **Hava Durumu:** Saatlik tahminde süs oklarının yerini çalışan önceki/sonraki düğmeleri aldı.
- **Hava Durumu:** Bir saat kartına tıklamak tarihini, saatini ve Celsius sıcaklığını gösterir; ayrıntılar kapatılabilir.
- **Hava Durumu:** Kaydırma sınırlarında düğmeler devre dışı kalır; Hareketi Azalt tercihine uyulur.
- **Kaldırma:** Kaldırma onayından sonra uygulamadan önce normal bir çıkış istenir.
- **Kaldırma:** Uygulama ve içindeki yardımcı süreçler kapanana kadar hiçbir dosya taşınmaz.
- **Kaldırma:** Kapanmayan süreçler ayrı bir zorla çıkma onayı ister; hata durumunda plan açık kalır.

### Changed
- **Menü çubuğu ayarları:** Uyanık Tut düğmeleri Güç ve Fan panelinden, gece modu öğeleri de sağ tık menüsünden yeni modüllere taşındı.
- **Dağıtım:** Depo özel olduğundan indirmek GitHub erişimi gerektiriyor.
- **Dağıtım:** Anonim Sparkle güncelleme adresine ulaşılamadığından bu sürüm Sürüm sayfasından indirilip elle kurulmalı.

### Fixed
- **Menü çubuğu paneli:** Hava durumu, AI ve diğer simgeler arasında tıklarken açma isteği kayboluyordu.
- **Menü çubuğu paneli:** Hızlı geçişte son hedef açılır; aynı simgeye yeniden tıklamak paneli kapatır.

### Removed
- **Bluetooth pilleri:** Ayrı menü çubuğu simgesi kaldırıldı. Önceden açıksa yeni modül bir kez kendiliğinden etkinleştirilir.

### Security
- **Hava Durumu:** API anahtarları Anahtar Zinciri’nde saklanır.

## 0.1.6 — November 7, 2026

### Features
- **Alt+Tab pencere geçişi:** Animasyonlu önizleme kartları, Alt basılıyken Tab/Shift+Tab ile seçim ve Alt bırakıldığında pencereyi öne getirme.
- **Alt+Tab pencere geçişi:** Dokuz kısayolun kendi süzgeç, görünüm ve bırakma ayarları var; pencere eylemleri özelleştirilebilir.
- **Kablo Etki Haritası:** Seçili USB/Thunderbolt aygıtı için bağlı diskleri, açık dosyaları, eşleşen TCP/SSH oturumlarını ve ekran/ses etkilerini gösterir.
- **Kablo Etki Haritası:** Donanım kanıtı ile kullanıcı eşleşmeleri ayrı tutulur; araç salt okunurdur.
- **Menü Çubuğu Düzenleyici:** Uygulamalar gizli bir grupta toplanabilir ve bir ok düğmesiyle gizlenip gösterilebilir.
- **Menü Çubuğu Düzenleyici:** Aranabilir bir liste içerir ve bir simgeyi açabilir.
- **Menü Çubuğu Düzenleyici:** macOS 27’de sistem panelleriyle uyumluluk sınırı araçta açıklanır.
- **Güncelleme merkezi:** Ayrı bir güncelleme merkezi, Homebrew dışındaki Sparkle uygulamalarını, isteğe bağlı App Store’u ve herkese açık GitHub sürümlerini kapsar.
- **Güncelleme merkezi:** Denetimler elle başlatılır; kurulum yayıncının kendi akışında sürer.
- **İnternet Kontrolü (deneysel):** İmzalı uygulama kimliğine göre izin/engelleme kuralları, bir bağlantı listesi ve bir Network Extension.
- **İnternet Kontrolü (deneysel):** Süzgeç açılışta kapalıdır; kullanmak macOS uzantı/ağ süzgeci onayı gerektirir.
- **İnternet Kontrolü (deneysel):** Kurallar yeni bağlantılara uygulanır; gerçek engelleme henüz tam doğrulanmadı.

### Changed
- **Dağıtım:** Depo özel olduğundan indirmek GitHub erişimi gerektiriyor.
- **Dağıtım:** Anonim Sparkle güncelleme adresine ulaşılamadığından bu sürüm Sürüm sayfasından indirilip elle kurulmalı.

## 0.1.5 — November 6, 2026

### Features
- **DMG yükleyici:** Yükleyici penceresinde MacPocket’in kendi simgesi, Uygulamalar’a sürükle-bırak kurulum, Retina arka planı ve Türkçe/İngilizce yönergeler var.
- **DMG yükleyici:** Otomatik güncellemeler mevcut ZIP ve Sparkle akışını kullanmaya devam eder.
- **SSH Yöneticisi:** SSH config düzenleme, bağlantı ve ProxyJump testi, Terminal, iTerm2 ya da Ghostty ile bağlanma için tek bir çalışma alanı.
- **SSH Yöneticisi:** Anahtarları, known_hosts’u ve yedekleri de yönetir; genel bir kısayolla hızlı bağlanma sunar.
- **SSH Yöneticisi:** Arayüz Türkçe ve İngilizce; tercihler ve yedekler mevcut SSH yöneticilerinden içe aktarılabilir.
- **AI kullanım takibi:** Claude, Codex/ChatGPT ve Grok kotaları menü çubuğundan, kullanım ekranından ve küçük yüzen bir panelden izlenebilir.
- **AI kullanım takibi:** Claude için ayrı profiller, profil klasörü keşfi, açık bir eylemle oturum açma ve hesap yönetimi var.
- **AI kullanım takibi:** Kota uyarıları ve hesap başına yenileme bekleme süresi eklendi.
- **Komut Çubuğu, Dosya Rafı ve Dock Önizlemeleri:** Araçlara ve içeriğe hızlı erişim, dosya/metin/görüntü toplama ve aktarma, Dock’tan pencere önizlemeleri.
- **Ekran görüntüsü ve fare araçları:** Kaydırmalı ekran görüntüleri, ekrana sabitlenen yakalamalar ve uygulama başına fare tuşu atamaları.

### Improved
- **Modüller:** Modülleri tek tek açıp kapatma ve kapalı modüllerin kaynaklarını serbest bırakma iyileştirildi.
- **Ses ve güncellemeler:** Uygulama başına ses yönlendirme, kanal tabanlı güncelleme kaynakları ve koşullu uyanık tutma iyileştirildi.
- **Araçlar:** Sekmelerdeki kart hizalaması düzenlendi.
- **Alt+Tab:** Panel uygulama odağını almadan açılır.
- **Alt+Tab:** Hızlı seçim, gecikmeli panel gösterimi ve Alt bırakıldığında seçili pencereye geçiş iyileştirildi.

### Removed
- **Araçlar:** Kenar çubuğunda ya da sistem ayarlarında bulunan işlevler için yinelenen araç kartları kaldırıldı.

### Security
- **DMG yükleyici:** DMG indirmesi Apple tarafından imzalanır ve onaylanır (notarize).
- **İzinler:** Her iznin hangi özellikler tarafından kullanıldığını gösterme iyileştirildi.

## 0.1.4 — November 5, 2026

### Features
- **Harf Biçimleri:** Türkçe/İngilizce İ/ı kurallarıyla 14 metin ve kod biçimi, canlı önizlemeyle.
- **Harf Biçimleri:** Satır satır toplu dönüştürme, kısaltma ve sayı bölme, Latin harf sadeleştirme.
- **Harf Biçimleri:** Tüm biçimler karşılaştırılabilir, tek tek ya da toplu kopyalanabilir; bir sonuç yeni girdi olarak kullanılabilir.
- **Harf Biçimleri:** Metin istatistikleri gösterilir, işlem yerelde kalır ve girdi 64 KiB ile sınırlıdır.
- **Pratik Araçlar:** Sol menüde JSON, Base64, URL kodlama, JWT, SHA-256/SHA-512 ve UUID için ayrı, çevrimdışı bir çalışma alanı.
- **Pratik Araçlar:** Parola ve belirteç üretir, Unix zamanını dönüştürür, satırları karşılaştırır, metin ya da Wi-Fi QR kodu oluşturur.
- **Pratik Araçlar:** Arama, kalıcı sık kullanılanlar, örnekler, geçici taslaklar, kopyalama ve metin/PNG dışa aktarma içerir.
- **Pratik Araçlar:** JSON büyük sayıları ve anahtar sırasını korur; JWT imzaları doğrulanmaz.
- **Hava Durumu:** Menü çubuğu sıcaklığı ve bir durum simgesini gösterir; hissedilen sıcaklık isteğe bağlıdır.
- **Hava Durumu:** Paneller saatlik ve beş günlük tahmini gösterir.
- **Hava Durumu:** Bir il ya da ilçe arayıp konumunu seçebilirsin; seçim uygulama yeniden açıldığında korunur.
- **Hava Durumu:** Konum panelden ya da Menü Çubuğu ayarlarından değiştirilebilir.
- **Hava Durumu:** Veriler saatte bir yenilenir; bağlantı hatalarında son başarılı veri tutulur.
- **USB Çıkarma Yöneticisi:** Harici fiziksel diskleri ve bölümlerini listeler; güvenli tekli ya da toplu çıkarma sunar.
- **USB Çıkarma Yöneticisi:** Diski kullanan süreçleri ve açık dosyaları gösterir; Finder’a ya da uygulamaya geçebilir.
- **USB Çıkarma Yöneticisi:** Dahili ve başlangıç diskleri korunur; yeniden takılan bir disk eski seçimi devralmaz.
- **Yerel Ağ:** Aygıtları ad, üretici, tür, IP/MAC ve gecikmeye göre listeler.
- **Yerel Ağ:** Wi-Fi, Ethernet ve elle eklenen VLAN aralıkları dahil birden çok ağ birlikte taranabilir.
- **Yerel Ağ:** Ayrıntı paneli ağ haritası, canlı ping, port taraması, risk uyarıları, Wake-on-LAN ve yeni aygıt bildirimi sunar.
- **Yerel Ağ:** Normal bir tarama, yardımcı servis aracılığıyla seçili tüm alt ağlarda MAC adreslerini ek düğme ya da parola olmadan bulur.
- **Yerel Ağ:** Doğrudan arama, normal taramada görünmeyen aygıtları da ekler.
- **Güç Zamanlaması:** Yinelenen uyanma/açılma ve uyku/kapanma saatleri ile tek seferlik olaylar.

### Improved
- **Araç arayüzleri:** Dar bir pencerede başlık eylemleri alt satıra geçer; kısa ayar ekranları kaydırılabilir.
- **Araç arayüzleri:** USB/Thunderbolt, disk sağlığı, Bluetooth, ağ trafiği ve başlangıç öğeleri ayrı yükleniyor, boş ve hata durumları gösterir.
- **Araç arayüzleri:** Ekran kaydı hazırlanıyor ve kaydediliyor aşamalarını gösterir; dosya tamamlandığında başarı bildirilir.
- **Araç performansı:** Ağ Trafiği’nde Sıfırla artık fazladan bir `nettop` başlatmıyor; eski sonuçlar yeni oturuma sızmaz.
- **Araç performansı:** Harici disk yokken USB çıkarma listesi üç yerine tek bir `diskutil` sorgusu yapar.
- **Araç performansı:** Hava Durumu dakikada bir denetim yerine saatlik yenilemeyi bekler; konum seçili değilse zamanlayıcı çalışmaz.
- **Yerel Ağ:** Diğer alt ağlardaki MAC adresleri SNMP ile eşleştirilir; eşleştirilemeyen arayüz MAC’leri için bir açıklama gösterilir.

### Fixed
- **Araç arayüzleri:** Arama odağı ve ağ haritasına klavyeyle erişim düzeltildi.
- **Araç arayüzleri:** Ses çıkışı hataları artık görünüyor.
- **Yerel Ağ:** MAC araması artık kaldırılmış bir ağ için sonuç yazmıyor.
- **Yerel Ağ:** Yalnızca Bonjour ile bulunan aygıtlar da listelenir.
- **Yerel Ağ:** Normal bir tarama artık yardımcının yeniden kurulumunu ya da onayını tetiklemiyor.

## 0.1.3 — November 4, 2026

### Features
- **Güncellemeler:** Sparkle ile otomatik güncellemeler; “Güncellemeleri Denetle…” menüsü, Ayarlar’da otomatik denetleme ve indirme.
- **Ekran Süresi:** Uygulama başına günlük ve saatlik süre, 7 ve 30 günlük grafikler. Boşta, kilitli ve uykuda geçen süre sayılmaz.
- **Kurulum sihirbazı:** İlk açılışta karşılama, canlı izin durumu ve Sistem Ayarları için sürükle-bırak kartı.
- **GPU:** Menü çubuğunda GPU kullanımını, işlemciyi ve belleği gösteren, ayrıntı paneli olan bir modül.
- **Ağ:** Ağ modülü için ping, Wi-Fi sinyali, VPN kilidi ve çevrimdışı uyarısı.
- **Menü çubuğu görünümleri:** CPU çekirdek çubukları, pasta ve disk okuma/yazma; sıcaklık için sensör seçimi.

### Improved
- **Menü Çubuğu Düzenleyici:** Canlı önizlemede sürükle-bırak sıralama, raftan ekleme/devre dışı bırakma ve yapılandırmak için tıklama.
- **Eşik renkleri:** Değer uyarı eşiğinde turuncuya, kritikte kırmızıya döner (%, °C, ms, dBm).
- **Bakım:** 8 görevle, tek parolalı yönetici görevleriyle, canlı durum ve son çalışma bilgisiyle yenilendi.

### Fixed
- **Derleme:** Sürüm derlemesindeki tüm derleyici uyarıları giderildi.
- **Kurulum sihirbazı:** Bir izin verildikten sonra macOS uygulamayı yeniden başlattığında kurulum sihirbazı kaldığı yerden devam eder.

### Security
- **Güncellemeler:** Güncellemeler imzalıdır.

## 0.1.2 — November 3, 2026

### Features
- **Wi-Fi Analizi:** Sinyal, gürültü, BSSID, yakındaki ağların kanal yoğunluğu ve modem için kanal önerisi.
- **Ağ Trafiği:** Hangi uygulamanın ne kadar indirip yüklediğini canlı gösterir.
- **Disk Sağlığı:** SSD yıpranması, yazılan veri ve sıcaklık (NVMe SMART).
- **USB ve Thunderbolt:** Bağlı aygıtlar, bağlantı hızı ve güç; yavaş kablo uyarısıyla.
- **Hosts Dosyası:** Alan adlarını yönlendir ya da engelle, grupları tek tıkla aç ve kapat.
- **Ekran Görüntüsü:** Bölge, pencere ve tam ekran yakalama, önizleme kartları, geçmiş ve işaretleme.
- **Ekran Ayarları:** Gizli HiDPI kipleri, yenileme hızı, ana ekran ve yansıtma.
- **Bluetooth Pilleri:** Logitech dahil aygıt pilleri ve düşük pil bildirimi.
- **Fan kontrolü:** Fan kontrolü ve Güç Merkezi’nde bir fan kartı.
- **Menü çubuğu:** En sıcak sensör ve Bluetooth pil göstergeleri.
- **Ayarlar:** Gizli Ayarlar’da animasyonlar, App Nap ve Dock ayarlarını içeren bir performans grubu.
- **Ekranlar:** Monitör hoparlörleri için ses düzeyi ve sessiz tuşları (DDC).
- **Temizlik:** Taramada profiller ve kategori seçimi.
- **Enerji:** Yeni bir Enerji sayfası.

### Improved
- **Temizlik:** Yeni bir tarama animasyonu.

### Changed
- **Platform:** macOS 27 temel sürüm oldu.

### Fixed
- **Bluetooth:** Şarj kablosuyla bağlı aygıtlar listede kalır.
