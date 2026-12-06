# Değişiklik Günlüğü

MacPocket’teki önemli değişikliklerin hepsi bu dosyada yer alır; CHANGELOG.md’nin Türkçe karşılığıdır. Her sürüm
yalnızca ilgili bölümleri şu sırayla listeler: Features (yeni özellikler), Improved (iyileştirmeler), Changed
(değişiklikler), Fixed (düzeltmeler), Removed (kaldırılanlar), Security (güvenlik). Sürüm başlıkları ve bölüm
adları, sürüm araçları okuyabilsin diye İngilizce kalır.

## Unreleased

### Improved
- **Yenilikler:** Her değişiklik büyük ikonlar olmadan, tireyle başlayan tek bir satırdır.

## 1.3.3 — December 6, 2026

### Features
- **Unutulan Süreçler:** MacPocket, kimse bakmazken yarım saat boyunca bir çekirdeği meşgul eden işleri fark eder: günler önce açılmış bir simülatör (Xcode Previews aygıtları dahil), bir testin geride bıraktığı başsız tarayıcı ya da terminali kapatılmış bir geliştirme sunucusu gibi. Birbirine ait süreçler tek iş olarak değerlendirilir, uyku süresi hiçbir zaman meşgul süre sayılmaz; uygulamaların, macOS’un kendisi ve açık bir terminalde ya da düzenleyicide çalışan hiçbir şey otomatik olarak durdurulmaz. Durdurmadan önce her süreç yeniden denetlenir; böylece eski bir süreç kimliğini devralmış bir sürece asla dokunulmaz, bir simülatör de parçaları öldürülmek yerine düzgünce kapatılır.
- **Unutulan Süreçler:** MacPocket’in bulduğu işler Sistem İzleme › Görev Yöneticisi’nin en üstünde, Genel Bakış’ta ve menü çubuğu panelinde görünür; ne kadar süredir çalıştığı, ne kadar meşgul olduğu ve bir terminalin ya da uygulamanın hâlâ sahibi olup olmadığı yazar. Bir bildirim Durdur, Çalışmaya devam etsin, 1 saat duraklat ve Hep yok say seçeneklerini sunar. Ayarlar › İzleme’de eşik ve süre, simülatörler, başsız tarayıcılar, geliştirme sunucuları, derleme araçları ve diğer süreçler için ne yapılacağı (kapalı, bildir ya da otomatik durdur), otomatik durdurmadan önceki bekleme, bir saat, dört saat ya da yarına kadar duraklatma, hep yok sayılanlar listesi ve son 50 durdurmanın geçmişi yer alır.

## 1.3.2 — December 6, 2026

### Features
- **Güncellemeler:** Arka planda bulunan yeni sürüm artık kendiliğinden bir pencere açmıyor. Kenar çubuğunun altında (kenar çubuğu gizliyken araç çubuğunda) ve menü çubuğu panelinin alt şeridinin üstünde küçük bir bildirim olarak görünür; indirildiğinde tek tıkla yeni sürümle yeniden başlatırsın, MacPocket menüsü de aynısını sunar. Performans testi, Homebrew işlemi, kaldırma, dosya silme ya da ekran kaydı sürerken yeniden başlatma bekler ve neden beklediğini söyler. Ayarlar › Genel › Güncellemeler, MacPocket’ın güncel olup olmadığını ya da son denetimin neden başarısız olduğunu Tekrar Dene düğmesiyle gösterir. Yeniden başlatmayı iptal edersen güncelleme kurulur ve MacPocket bir sonraki çıkışta yeniden açılır. Ekran kaydı sürerken çıkmak artık önce sorar; dosya silme ya da kaldırma sırasında çıkış uyarısı artık Homebrew’dan söz etmiyor.
- **Yenilikler:** Bir güncellemeyle yeniden başlattığında Yenilikler penceresi, sahip olduğun sürümden bu yana nelerin değiştiğini en yeniden başlayarak Türkçe ya da İngilizce listeler; her yeni özelliğe giden bir Aç düğmesi vardır, düzeltmeler ve önceki sürümler katlanmış durur. Çıkışta kurulan bir güncelleme bunun yerine Genel Bakış’ta bir kart gösterir; yalnızca düzeltme içeren bir sürüm hiçbir şey göstermez. Yenilikler her zaman MacPocket menüsünde ve Ayarlar › Hakkında’dadır; Değişiklik Günlüğü artık macpocket.app’teki değişiklik günlüğünü açar.

### Improved
- **Güncellemeler:** MacPocket Türkçe çalışırken güncelleme penceresi sürüm notlarını Türkçe gösterir.

### Changed
- **Güncellemeler:** Yeni sürümler varsayılan olarak arka planda indirilir ve MacPocket’ten çıktığında kurulur; MacPocket kendi kendine yeniden başlamaz. Arka planda indirmeyi Ayarlar › Genel › Güncellemeler’den kapatabilirsin; orada daha önce yaptığın seçim korunur.

### Security
- **Güncellemeler:** MacPocket yalnızca güncellemenin değil güncelleme listesinin de imzasını denetler ve bir güncellemeyi açmadan önce doğrular; yolda değiştirilmiş bir liste ya da arşiv reddedilir.

## 1.3.1 — December 6, 2026

### Features
- **Başlangıç Öğeleri:** Sayfa, uygulamaların kendi paketlerinde taşıdığı giriş öğelerini ve yardımcıları da listeler; üzerinde işlem yapabileceklerini macOS’un ve uygulamaların yönettiklerinden ayırır. Kendi ajanlarını yerinde açıp kapatabilirsin, programı silinmiş kalıntılar işaretlenir, kendi kalıntıların ve bozuk dosyaların onaydan sonra Çöp Sepeti’ne taşınabilir; tüm kullanıcılar için kurulmuş kalıntılar ve bozuk dosyalar için onları kaldıran Terminal komutu kopyalaman için gösterilir.
- **Uygulama Dondurucu:** Sayfa kaç uygulamanın dondurulduğunu “Tümünü çöz” düğmesiyle birlikte gösterir; bir kural, uygulamasını yalnızca Mac pille çalışırken dondurabilir. Ses çalan ya da kaydeden uygulamalar hiçbir zaman dondurulmaz; terminaller ve kod düzenleyiciler gibi dondurulamayan uygulamalar nedeniyle listelenir. Bir uygulamanın çalışan iki kopyası varsa her birinin konumu ve sürümü gösterilir.

### Improved
- **Araçlar:** Hızlı İşlemler’in Araçlar sayfasında, Sistem ve Bakım altında kendi kutucuğu var. Önceden yalnızca Genel Bakış’tan ve Komut Çubuğu’ndan açılabiliyordu.

### Changed
- **USB ve Thunderbolt:** Kablo Etki Haritası, sayfanın “Çıkarırsam ne olur?” paneline dönüştü: bir USB aygıtı ya da Thunderbolt bağlantı noktası seçtiğinde, kablosuna bağlı diskleri, açık dosyaları, ağ oturumlarını ve ekranları önce tek satırda, sonra ayrıntılı görürsün; çıkarma işi Disk Yöneticisi’ne bırakılır. Thunderbolt SSD’nin diski kendi kablosunun altında listelenir, Mac’in kendi ağ bağlantı noktaları elle eşleştirme için önerilmez, diskler ve açık dosyalar yalnızca bir şey seçtikten sonra denetlenir. Eski aracın bağlantıları, sık kullanılanları ve son açılan sayfası USB ve Thunderbolt’u açar.

### Fixed
- **Başlangıç Öğeleri:** Tüm Mac için kapatılmış daemon’lar ve Giriş Öğeleri › Arka Planda İzin Ver altında izin verilmemiş öğeler artık açık görünmüyor. Başlangıç klasörlerindeki bozuk, boş ya da okunamayan dosyalar sessizce atlanmak yerine listelenir; öğeler, bulunabildiğinde ait oldukları uygulamanın adı ve simgesiyle gösterilir.
- **Gizli Ayarlar:** Pencere yeniden boyutlandırma hızı kaydırıcısını en hızlı konuma getirmek artık her Uygula işlemini başarısız kılmıyor; kaydırıcı değerleri her zaman ayarın kabul ettiği aralıkta kalır.
- **Ayarlar:** Bir güncelleme bir seçenek eklediğinde ya da değiştirdiğinde, önceki sürümün kaydettiği araç ayarları korunur. Önceden eksik ya da adı değişmiş tek bir seçenek, Ekran Görüntüsü, Ekran Kaydı, Ses Çıkışı, Kapatma Koruması, Uygulama Dondurucu, Trackpad, Parlaklık ve Hız Testi gibi bir aracın tüm ayarlarını sıfırlayabiliyordu.
- **Hızlı İşlemler:** “Diskleri çıkar”, meşgul bir diskin bağlantısı kesilirken artık MacPocket’i dondurmuyor. Önce çıkaracağı disklerin listesiyle sorar, listelenen bir diskin yerine geçen başka bir diski asla çıkarmaz, ardından çıkarılamayan her diski ve onu tutan uygulamayı adıyla söyler. Uyutma ve Çıkarma onaylarında “Bir daha sorma” seçeneği var; Masaüstü Simgeleri kutucuğu da notunu artık kesmiyor.
- **Kapatma Koruması:** ⌘Q ve ⌘W, klavye düzeninde Q ve W yazan tuşlarda korunur; önceden Türkçe-F ya da AZERTY gibi düzenlerde korumasız kalıyordu. MacPocket çalışırken Erişilebilirlik iznini vermek ya da geri almak yeniden başlatmadan etkili olur; sayfa, modül kapalıyken de gerçek durumu gösterir.
- **Bakım:** “Dock, Finder ve Menü Çubuğu”, Finder çalışmıyorken de Dock’u ve menü çubuğunu yeniden başlatır; önceden görev bir hatayla durup kalan yeniden başlatmaları atlıyordu.
- **Araçlar:** Araçlar sayfasında arama, araçları İngilizce adlarıyla ve Türkçe harfler olmadan yazılan Türkçe adlarıyla da bulur; kenar çubuğu ve Komut Çubuğu ile aynı şekilde. Önceden “clipboard”, “mouse” ya da “gecis” gibi aramalar hiçbir şey bulmuyordu.
- **Güç Zamanlaması:** Tek seferlik bir olay eklemek ya da iptal etmek veya parola istemini kapatmak, yinelenen zamanlamadaki kaydedilmemiş değişiklikleri artık silmiyor. Hiçbir gün seçilmeden açılan bir olay artık kaydedilemiyor; önceden sayfa kaydedildi derken olay sessizce kaldırılıyordu.
- **USB ve Thunderbolt:** Thunderbolt aygıtının bağlantı hızı macOS 27’de yeniden gösteriliyor; bağlı bir bağlantı noktası “en fazla” yerine bağlantısının çalıştığı hızı gösterir; SSD gibi yalnızca Thunderbolt olan bir aygıtı takmak ya da çıkarmak, Yenile’ye basmadan sayfayı günceller.
- **Uygulama Dondurucu:** “Şimdi dondur”, bir uygulamayı sen öne getirene ya da çözene kadar dondurulmuş tutar; önceden birkaç saniye içinde geri alınıyordu. Safari, Mail ve web sayfası gösteren diğer uygulamalar artık tamamen durur; terminalde başlattığın komutlar ise çalışmaya devam eder. Terminaller, kod düzenleyiciler ve MacPocket’in kendisi artık dondurulamıyor. MacPocket beklenmedik biçimde kapanırsa bir sonraki açılış dondurulmuş bıraktığı her şeyi çözer; dondurulmuş uygulamalar oturum kapatma, yeniden başlatma ve kapatmadan önce çözülür.

### Removed
- **Araçlar:** Sistem Raporları kaldırıldı. Ham komut çıktısı başka yerlerde düzenli biçimde gösteriliyor: bellek baskısı ve takas Sistem İzleme › Genel’de; uykuyu engelleyenler, güç ayarları ve ısıl durum Güç Merkezi’nde; disk alanı Disk Yöneticisi’nde. Eski bağlantılar ve hatırlanan son araç Sistem İzleme’yi açar. Arayüz başına paket ve hata sayaçları ile açık dosyalar listesi artık gösterilmiyor.

## 1.3.0 — December 6, 2026

### Features
- **Menü Çubuğu Düzenleyici:** Her uygulamanın simgeleri üç gruptan birine girer: görünür, gizli (genişletildiğinde gösterilir) ya da her zaman gizli. Gizli simgeler denetimi isteğe bağlıdır ve simgesi seçilebilir; o olmadan simgeleri genel bir kısayol, “Tümünü Geçici Göster” ve menü çubuğu panelindeki liste gösterir. Gösterilen simgeler seçtiğin süreden sonra yeniden gizlenir; daraltılmış seçim yeniden başlatmadan sonra korunur.
- **Menü Çubuğu Düzenleyici:** Simgeler MacPocket’in listesinden yeniden sıralanabilir (sürükleyerek, taşıma düğmeleriyle ya da VoiceOver eylemleriyle); MacPocket gerçek simgeyi menü çubuğunda taşır ve sonucu denetler.
- **Fare:** Tuşlar, Kaydırma ve İmleç sekmeleri olan tek bir Fare aracı. Tuşlar artık Mission Control’ü, Uygulama Exposé’yi, masaüstünü ve Uygulamalar’ı açabilir, Spaces arasında geçebilir, sekme kapatıp açabilir ve yeniden açabilir, medyayı ve ses düzeyini denetleyebilir, orta tık gönderebilir. Kaydırma’da dikey ve yatay hız ayrıdır; ⌥ daha hızlı, ⇧ yana kaydırır. İmleç fare hızını ayarlar ve hızlanmayı kapatabilir; kapatıldığında özgün ayarlar geri gelir.
- **Trackpad:** Yeni Trackpad aracı üç ve dört parmakla dokunmaya eylem atar (varsayılan olarak orta tık) ve macOS aynı hareketi kullandığında uyarır.
- **Dock Önizlemeleri:** Küçük, orta ya da büyük önizlemeler; pencere sırası (son kullanılan, ada göre, açılış sırasına göre); küçültülmüş pencereleri gösterme seçeneği; bir pencereye geçmek için 1–9; kapatmak ve küçültmek için ⌘W ve M; kapatmak için orta tık; Yeni Pencere, Tümünü Gizle ve Çık içeren bir menü.
- **İstatistik Çubuğu:** Bluetooth modülü, pili en düşük olan yerine seçtiğin bir aksesuarı gösterebilir (o aksesuar uzaktayken en düşüğe döner), aksesuarları gizleyebilir (menü çubuğu değerine, en düşük seçimine ve bildirimlere girmezler ama yeniden gösterilebilsinler diye listede kalırlar) ve gösterilen aksesuar şarj olurken değerin yanına bir şimşek çizer.

### Changed
- **Araçlar:** Araçlar dört kategoride toplandı: Masaüstü ve Verimlilik, Ekran ve Ses, Giriş ve Aygıtlar, Sistem ve Bakım. Fare Tuşları ve Fare Kaydırma, Fare aracı oldu; bağlantıları ve sık kullanılanları onun sekmelerini açar.
- **İstatistik Çubuğu:** Bluetooth pilleri tümüyle İstatistik Çubuğu › Bluetooth’ta: her aksesuar düzeyleriyle (AirPods sol, sağ ve kutu), düşük pil uyarısı ve eşiği, Logitech için Giriş İzleme istemi. Paneldeki “Bluetooth Pilleri…” düğmesi o modülü açan “Ayarlar…” oldu.

### Fixed
- **Menü Çubuğu Düzenleyici:** Gizli simgeler MacPocket yeniden başladıktan sonra artık yeniden görünmüyor; listeden açılan bir simge sonrasında yeniden gizlenir.
- **Dock Önizlemeleri:** Eski ayarlar bir güncellemeden sonra sıfırlanmak yerine korunur; Dock simgesine tıklamak önizlemesini artık hemen yeniden açmıyor.
- **İstatistik Çubuğu:** Bluetooth eşiğini değiştirmek ya da bir aksesuarı gizlemek aynı düşük pil bildirimini artık yeniden göndermiyor; şarj olan bir aksesuar bildirilmez.
- **İstatistik Çubuğu:** Giriş İzleme izni verildikten sonra Logitech pil düzeyleri beş dakika yerine bir dakika içinde görünür; gelip giden AirPods ve Logitech aksesuarları daha çabuk, liste açıldığında ise hemen gösterilir.
- **İstatistik Çubuğu:** Bluetooth pil düzeyleri artık anlamsız bir ondalık basamak göstermiyor; VoiceOver her aksesuarın düzeylerini şarj, düşük ve gizli durumuyla okur.

### Removed
- **Araçlar:** Bluetooth Pilleri sayfası; eski bağlantısı İstatistik Çubuğu › Bluetooth’u açar.

## 1.2.2 — December 2, 2026

### Features
- **Performans:** MacPocket Puanı’nın yanındaki “Nasıl hesaplanır?”, puanı ekrandaki sonuçtan alınmış bir örnekle açıklar: her testin referans Mac’le karşılaştırması, grubun geometrik ortalaması, ardından genel puan ve diskin neden ayrı puanlandığı.
- **Performans:** Her sonuç, testin günlük kullanım için ne anlama geldiğini ve referans Mac’le nasıl karşılaştırıldığını tek satırda söyler; bir anahtar bunun yerine karşılaştırılan çalıştırmaya göre değişimi gösterir. Ham çıktı ve tüm disk testleri bir tık uzakta kalır.
- **Performans:** Her sürücü kartı, Apple’ın yayımladığı ProRes veri hızlarına göre sürücünün 4K ve 8K ProRes oynatma ve kayıt için ne kadar yeterli olduğunu gösterir (“Rahat”, “Sınırda”, “Yetmez”).
- **SSH Yöneticisi:** “SSH Yedeği Al…”, config’i, Include dosyalarını, anahtarları ve known_hosts’u seçtiğin yeni ve yalnızca sana açık bir klasöre kopyalar; “Yedekten Geri Yükle…” (SSH Ayarları’nda ve boş başlangıç ekranında) bunları yeni bir Mac’e geri getirir: boş bir yapılandırmada dosyanın tamamı olduğu gibi döner, anahtarlar ve Include dosyaları yalnızca sahibine açık izinler alır, eksik known_hosts girdileri eklenir ve hiçbir şeyin üzerine yazılmaz. Ardından bir rapor her anahtar çiftini, her hostu `ssh -G` ile ve izinleri denetler, anahtarları ajana ve Anahtar Zinciri’ne ekler.
- **SSH Yöneticisi:** İzin denetimi, ssh’in reddedeceği (ya da başka bir kullanıcıya ait) ~/.ssh, config, özel anahtar, .pub ve known_hosts dosyalarını bulur ve tek tıkla düzeltir; yalnızca izin kiplerini değiştirir, sembolik bağlantıları asla izlemez ve hiçbir şeyi silmez.
- **SSH Yöneticisi:** SSH Ayarları’nda config ve known_hosts yollarının yanında “Finder’da Göster”.

### Changed
- **SSH Yöneticisi:** Araç çubuğundaki kaydedilmemiş değişiklik durumu artık test sonuçlarına sıkışmıyor: kaydetme incelemesini açar, vazgeçmeyi önerir; kaydedilecek bir şey varken Kaydet, araç çubuğunun öne çıkan düğmesi olur.
- **SSH Yöneticisi:** İçe aktarma, kaynağın known_hosts girdilerini de getirir; anahtarı bu Mac’tekinden farklı olan bir host çakışma olarak listelenir ve yalnızca sen seçersen eklenir.
- **SSH Yöneticisi:** Her kayıtta alınan yedeklerin adı Kayıt Geçmişi oldu; böylece tam bir SSH yedeğiyle karıştırılmıyorlar. `Host *` bloğu takma ad yerine “Desen” ve ne işe yaradığını gösterir.

### Fixed
- **Genel Bakış:** Hızlı Ayarlar’daki anahtarın adı artık “Gizli dosya ve klasörler” ve ne yaptığını söylüyor: Finder’da gizli dosyaları ve Library gibi gizli klasörleri gösterir.
- **SSH Yöneticisi:** Henüz ~/.ssh/config dosyası olmayan bir Mac’e içe aktarmak ya da oraya ilk hostu eklemek artık başarısız olmuyor: dosya önce, yalnızca senin okuyabileceğin biçimde oluşturulur.
- **Genel Bakış:** Pano geçmişi kapalıyken sistem panosunu temizlemek önce sorar, çünkü içerik geri getirilemez; geçmiş açıkken tek tık olarak kalır ve içerik geçmişte durur.
- **Araç çubuğu:** Yenile, duraklat ve yenileme aralığı yalnızca canlı izleme gösteren sayfalarda (Genel Bakış, Sistem İzleme, Güç ve İstatistik Çubuğu) görünür; Ayarlar düğmesi ise araç çubuğunda yalnızca Ayarlar ile biten kenar çubuğu gizliyken görünür.

### Removed
- **SSH Yöneticisi:** config, known_hosts ve içe aktarma klasörü için iCloud indirme desteği.

## 1.2.1 — December 1, 2026

### Features
- **İstatistik Çubuğu:** “Yalnız simgeler”, her menü çubuğu öğesini ve açtığı panelin CPU, Bellek, Disk… sekmelerini en az yer kaplayacak biçimde yalnızca simgeleriyle gösterir; her biri yeniden kapatıldığında dönmek üzere kendi görünümünü korur.
- **İstatistik Çubuğu:** Genel sayfası artık açılır menülerle sıkı bir ayar listesi: Menü çubuğu (göster, yerleşim, yalnız simgeler, yenileme, boyut birimi), Tüm öğeler (metin boyutu, etiket, simge, renk kuralı, vurgu rengi ve ondalıklar her öğe için tek seferde; farklı olduklarında “Karışık”), Gruplu simge ve Panel. Panel seçenekleri sekme stilini (simge ve ad, yalnız simge, yalnız ad), yüksekliğini, açılış sekmesini ve hangi sekmeleri gösterdiğini, menü çubuğu öğelerini kapatmadan seçer. Her modülün ayarlarındaki stil satırları da açılır menü oldu.
- **İstatistik Çubuğu:** Gruplu öğenin sabit simge stili başka bir simge kullanabilir: galeriden birini seç ya da herhangi bir SF Symbol adını yaz.
- **Uyanık Tut:** Menü çubuğu öğesi fincan, göz, ay, ampul ya da şimşek kullanabilir (kapalıyken çizgili, uyanıkken dolu); üzerine sağ tıklamak, en son seçtiğin süreyle uyanık tutmayı başlatabilir ya da durdurabilir.
- **Uyanık Tut:** Mac’i günün belirli bir saatine kadar uyanık tut (“18:30’a kadar”; o saat geçtiyse ertesi gün). Güç sayfası ve menü çubuğu süreyi Başlat düğmesi olan tek bir açılır menüden seçer; menü son seçimi hatırlar.
- **Uyanık Tut:** Pil koruması, pille çalışırken şarj %10, %20 ya da %30’a düştüğünde oturumu bitirir ve nedenini söyler.
- **Uygulamalar:** Sayfa; bulunan uygulamaların, mevcut güncellemelerin, 90 gündür açılmamış uygulamaların, kalıntıların ve İndirilenler ile Masaüstü’ndeki yükleyici dosyalarının özetiyle açılır; her birinde bir İncele düğmesi ve tek bir ana eylem var. “Uygulamaları Yönet”; Kaldırıcı, Güncelleyici ve Artıklar bölümleri, sayılarıyla süzgeçler (tümü, kullanılmayan, şüpheli, seçili, mağazaya ve geliştiriciye göre), arama, ada, boyuta ya da son kullanıma göre sıralama ve işaretlenen uygulamaları birlikte kaldıran bir kontrol listesi olan bir yönetici açar.
- **Performans:** MacPocket arka plandayken bir performans ya da stres testi bittiğinde, bir bildirim puanı ya da kararlılığı bildirir (bildirimlere izin verildiyse).
- **Onaylar:** Uygulama, yükleyici dosyası ve kalıntı kaldırma, rafı temizleme ve kesinti geçmişini temizleme onaylarında “Bir daha sorma” kutusu var; işaretlendiğinde düğme hemen işlem yapar. Ayarlar › Genel › Onaylar onları yeniden gösterir.

### Changed
- **Uygulamalar:** Kaldırma, birden çok uygulamayı birlikte kaldırma, uygulama kalıntıları ve yükleyici dosyaları her zaman kalıcı olarak siler, böylece yer hemen geri gelir; Çöp Sepeti seçeneği bu sayfadan kalktı. Her onay neyin gideceğini adıyla söyler ve geri alınamayacağını belirtir.
- **Uygulamalar:** Boyutlar, son kullanım ve imzalar arka planda paralel ölçülür ve uygulama değişene kadar hatırlanır; böylece liste hemen görünür ve ilerledikçe dolar.

### Fixed
- **Ağ tanılama:** Trafik geçerken ping’i yanıtlamayan bir modem (ya da ağ) yeşil onay olmadan “Ping’e kapalı” olarak görünür; sonuç artık modemin yanıt verdiğini söylemiyor ve suç zayıf Wi-Fi sinyaline yüklenmiyor. Ağ geçidi yokken sonuç artık modemin çalıştığını söylemiyor. Her adım VoiceOver’a sorunsuz mu yoksa hatalı mı olduğunu söyler.
- **Wi-Fi:** macOS bağlantı hızı bildirmediğinde “0 Mb/s” yerine “—” gösterilir, gizli BSSID için Konum izni gerektiği söylenir; macOS’un gerçek ölçümler arasında döndürdüğü yer tutucu örnek (−128 dBm, gürültü 0) artık Wi-Fi sayfasında, menü çubuğu öğesinde ya da tanılamada yanıp sönmüyor; son gerçek ölçüm kalır.
- **Sürücüler:** Sürücüden yavaş bir bağlantı (“Darboğaz: PCIe 3.0 ×4”) uyarı üçgeni olarak değil bilgi olarak gösterilir ve Disk Yöneticisi’nde üzerine gelindiğinde kendini açıklar. Rozet simgeleri artık VoiceOver tarafından sesli okunmuyor.
- **Güç:** Zamanı geçmiş zamanlanmış güç olayları artık yaklaşan olarak listelenmiyor.
- **Sensörler:** DC giriş gücü yardımı artık dönüşüm kayıplarını içerdiğini iddia etmiyor; neyi ölçtüğü modele göre değişir.
- **Disk:** macOS’un kendiliğinden boşaltabileceği alanın adı “temizlenebilir” oldu ve Disk Temizleyici’nin temizleyebildiklerinden ayrı tutulur.
- **Sağlık:** Disk eğilimi uyarısı “Disk neredeyse dolu” yerine diskin ne zaman dolabileceğini söyler (“Bu hızla disk yaklaşık 12 günde dolabilir”); ayrıntısı tahminin nasıl yapıldığını açıklar.
- **Yerel ağ:** Ağda bulunan ve ping’i yanıtlamayan bir modem “Yanıt yok” yerine “Ping’e kapalı” olarak görünür.
- **Performans:** “Başlat”, “0 sn” tahmin etmek yerine neden kullanılamadığını söyler (test yok ya da disk testi için sürücü yok); çalıştırma uyarıları Testler sekmesinde kalır ve “Durduruldu” kapatılabilir; tek bir sonucu silmek önce sorar.
- **Performans:** Geçmiş grafiği eksenini puanlara uydurur ve yalnızca geçerli test sürümünü çizer; puan çubukları hızlı Mac’lerde artık 2.000’de dolmuyor; karşılaştırma menüsü çalıştırmaları birbirinden ayırır ve kullanılanı işaretler; eski bir sonuç bunu söyler ve en yeniye dönüş yolu sunar; puanlanmayan test dosyası boyutları çalıştırmadan önce işaretlenir.
- **Performans:** Kopyalanan özet, genel bir liste yerine sonucu düşürmüş olabilecek koşulları adıyla söyler.
- **Performans:** Daha yeni bir sürümün yazdığı geçmiş, ek alanlarını ve tarihe göre sırasını korur; ilk seçilen sürücü başarısız olduğunda ölçüm yapabilen sonraki sürücü puanlanır; dosya sistemi tam boşaltmayı desteklemeyen sürücüler (bazı FUSE/NTFS sürücüleri) başarısız olmak yerine fsync’e döner.
- **Erişilebilirlik:** Performans sayfasında test dosyası açılır menüsünün bir adı var, puan çubukları ve stres kutucukları değerlerini okur, süs simgeleri gizlenir, disk hücreleri neyi ölçtüklerini söyler ve VoiceOver puanı kurulumdan önce okur.
- **Durum renkleri:** Artık her ekran tek bir sınır kümesi kullanıyor; böylece aynı ölçüm bir sayfada turuncu, ötekinde normal görünmüyor: disk %90 dolulukta uyarır, %95’te kritiktir (Disk Yöneticisi önceden %80’de, menü çubuğu paneli %85’te uyarıyordu); sıcaklık 80/95 °C, pil %20/%10, Wi-Fi −70/−80 dBm, takas 2/8 GB. Bir menü çubuğu öğesinin kendi sınırları, ayarlandıysa o öğe için geçerli olmaya devam eder.
- **Durum renkleri:** Tam şarjlı bir Bluetooth aygıtı ya da en yüksek hızdaki bir fan, menü çubuğu panellerinde artık turuncu ya da kırmızı çizilmiyor.
- **Bellek baskısı:** macOS’un tanımlamadığı bir düzey, bellek kartında “Kritik”, menü çubuğunda “Bilinmiyor” yerine her yerde “Bilinmiyor” olarak görünür.
- **Wi-Fi:** “Orta” ve “Zayıf”, sinyalin turuncuya ve kırmızıya döndüğü noktalarda, −70 ve −80 dBm’de başlar.
- **Uygulamalar:** Bir uygulama klasöründeki sembolik bağlantılı bir uygulama, hemen ardından listelenen klasördeki uygulamaları artık gizlemiyor.
- **Disk Yöneticisi:** Finder bir APFS sürücüsünü (çoğu harici SSD) hemen çıkarabilirken, MacPocket’te çıkarma artık “kullanımda” hatasıyla başarısız olmuyor: sürücü çıkarılmadan önce APFS kapsayıcısının bölümlerinin bağlantısı kesilir. Çıkarıldıktan sonra kasası bağlı kalan bir sürücü, yeniden Çıkar önermek yerine “Çıkarıldı · kabloyu çekebilirsin” olarak işaretlenir.
- **Arama alanları:** Arama alanları, sen yazarken sistemin odak halkasını gösterir.
- **Metin alanları:** Bir pencerenin boş bir yerine tıklamak metin alanındaki düzenlemeyi bitirir; böylece imleç artık orada kalmıyor.
- **Araçlar:** Pratik araçların metin kutuları ve bir AI hesabının adı, düzenlerken odak halkasını gösterir.
- **Raf ve Ağ:** Rafın sabitlenmemiş öğelerini ve internet kesinti geçmişini temizlemek artık önce sorar ve neyin silineceğini söyler; bir raf öğesini ya da bir internet kontrol kuralını kaldırmak yıkıcı işlem olarak işaretlenir.
- **Erişilebilirlik:** Ekran görüntüsü geçmişi kutucuklarındaki “…” menüsünün VoiceOver için bir adı var; Esc, menü çubuğunun bağlantı ekleme panelini kapatır.
- **Uygulamalar:** Yükleyici dosyaları sayfası boş ve hata durumlarını ortalar; boş boyutlar “Zero kB” yerine “0 KB” olarak görünür.
- **İstatistik Çubuğu:** AI Kotaları öğesinin uyarı ve kritik kaydırıcıları artık öğenin renklerini değiştiriyor: öğenin her zaman kullandığı, AI Kotaları penceresindeki uyarı düzeylerini düzenliyorlar; önceden onları oynatmak hiçbir şey yapmıyordu.
- **İstatistik Çubuğu:** Bluetooth Pilleri öğesi, paneli ve sayfasıyla aynı renklendirilir: düşük pil eşiğinde ya da altında kırmızı, eşiğin 15 puan üstüne kadar turuncu. İstatistik Çubuğu aynı eşiği düzenler; sayfada değiştirmek öğeyi hemen yeniden renklendirir.
- **İstatistik Çubuğu:** Güç paneli pil halkasını sabit %10 ve %20 yerine öğenin pil eşikleriyle renklendirir; böylece halka ve öğe her şarj düzeyinde aynı şeyi söyler.
- **İstatistik Çubuğu:** Gruplu öğenin uyarı noktası artık Genel Bakış ve Sağlık öğesiyle aynı kararı verir (tek bir sağlık raporu); buna ek olarak Ayarlar › Bildirimler’de belirlenen uyarı eşiğinin altındaki düşük pili de gösterir. Nokta artık Genel Bakış’ın sorunsuz dediği bir disk için uyarmıyor ya da Genel Bakış ısı veya takas için uyarırken kapalı kalmıyor.
- **Ağ:** Genel Bakış’taki, Ağ Trafiği sayfasındaki ve Sağlık ipucundaki indirme ve yükleme hızları ile aktarılan veri artık menü çubuğundaki gibi İstatistik Çubuğu’nda seçilen boyut birimini (ikili ya da ondalık) kullanıyor. Disk boyutları Finder’daki gibi ondalık kalır.
- **Ekranlar:** Menü çubuğundaki gece modu, Ekranlar sayfasıyla aynı duraklatmayı sunar: gündüz de “Bir saatliğine kapat”, bitirmek için “Yeniden aç”. “Elle ayarlandı” notu, sayfadaki gibi yalnızca bir zamanlama çalışırken görünür.
- **Pano:** Menü çubuğunda, seçince yapıştırma kapalıyken tıklama “kopyala” der, görüntüler artık “düz metin” önermiyor; menü, Pano Geçmişi sayfasındaki gibi dosyalar için “Finder’da göster” ve bağlantı temizlemeyi ekler.
- **İstatistik Çubuğu:** Başlatıcı ve Olaylar öğeleri, izleme duraklatılmışken de bir sık kullanılan eklendiğinde ya da bir olay kaydedildiğinde güncellenir.
- **Uyanık Tut:** “Ekranı da açık tut”u değiştirmek artık bir sonraki oturumu beklemeden, hem Güç sayfasında hem menü çubuğunda süren oturumu hemen değiştiriyor; ikisi de oturumun gerçek durumunu gösterir. Güç sayfası ve menü çubuğu artık aynı süreleri sunuyor (15 dk, 30 dk, 1, 2, 4 ve 8 saat ya da durdurulana kadar); açık bir menü çubuğu paneli, pencerede otomasyonun açılıp kapatılmasını izler.

## 1.2.0 — November 30, 2026

### Improved
- **Sistem İzleme:** Genel Bakış’ta tek bir bellek ve takas kartı var: bileşenlerin halka grafiği (önbellekteki dosyalar ve boş bellek ayrı, toplamı her zaman fiziksel belleğe eşit), kullanılan takas kadar dolan ve dolmaya yaklaştıkça önce turuncuya sonra kırmızıya dönen bir depo ve takas toplamıyla birlikte çekirdeğin bildirdiği baskı. Bellek temizleme bölümü, dosya önbelleğini Bakım’daki mevcut `purge` göreviyle temizler (tek bir yönetici istemi, önce onay alınır), gerçekten boşaltılan önbelleği öncesi ve sonrası ölçümünden bildirir ve baskıya göre önerir: baskı normalken temizlenecek bir şey yoktur, yükseldiğinde belleği uygulamalar tutuyordur ve belleğe göre sıralanmış Görev Yöneticisi’ne bir kısayol sunulur.
- **Sistem İzleme:** İşlem Gücü sekmesi işlemciyi ve GPU’yu son bir dakika boyunca yumuşak eğriler olarak birlikte çizer; her çekirdeğin yükünü ince sütunlarla (verimlilik çekirdekleri yeşil, performans çekirdekleri sayfa renginde; türler sistemden okunur, böylece her Apple çip kuşağında çalışır) yük ortalamalarıyla birlikte, GPU’yu halkalarla ve yanında grafik geliştiricileri için bir Metal bellek ve sahne kartıyla (kullanılan ve ayrılan bellek, parametre arabelleği, bölünmüş sahneler ve pencere boyunca artışları) gösterir.
- **Görev Yöneticisi:** Bir uygulamanın süreçleri (bir tarayıcı ve yardımcıları) toplamlarıyla tek satırda toplanır; bunu kapatan bir anahtar var. Liste varsayılan olarak en yoğun 60 satırı, geri kalanı için de “Tümünü göster”i gösterir (arama her zaman tüm süreçleri kapsar); bu da listeyi akıcı tutar. Büyüme sütunu, bir sürecin yerleşik belleğinin liste ilk gösterildiğinden bu yana ne kadar değiştiğini gösterir (Sütunlar menüsünden sıfırlanabilir); listenin üstündeki şerit süreç ve iş parçacığı sayılarını, CPU ve bellek kullanımını, CPU’ya ve belleğe göre en yoğun süreci gösterir (tek tıkla seçilir). Satırlar daha kısa, uygulama simgeleri gösteriyor ve CPU ile bellek sayılarının arkasında bir çubuk var; ayrıntı paneli yalnızca bir süreç seçildiğinde açılır.
- **Menü çubuğu:** CPU paneli verimlilik çekirdeklerini yeşil, performans çekirdeklerini her zamanki renkte gösterir. Türler sistemden okunur, böylece her Apple çip kuşağında çalışır; Intel Mac’te tek renk görünür.
- **Görev Yöneticisi:** Süreç listesi artık “Sistem ve diğer süreçler” satırıyla bitiyor: MacPocket’in tek tek okuyamadığı sistem süreçlerinin (kernel_task ve WindowServer gibi) ve bu arada çıkmış süreçlerin CPU’su; böylece satırların toplamı başlıktaki toplama eşit olur. Süzülmemiş listede, tüm Mac ölçeğinde gösterilir.
- **Genel Bakış:** Uyanık Tut kutucuğu artık otomatik uykunun normal çalıştığını söylemek yerine Mac’i uyanık tutan diğer uygulamaları ve caffeinate gibi araçları adıyla söylüyor. Apple’ın kendi sistem servisleri listelenmez.
- **Genel Bakış:** Kutucuklar, bitmeyen bir “…” ya da eski bir sonuç göstermek yerine bir şey başarısız olduğunda (uygulamaları okuma, hız testi, temizlik taraması, pano, Uyanık Tut) bunu söylüyor; canlı izleme duraklatıldığında ya da ölçümler güncellenmeyi bıraktığında bir şerit bunu belirtir. Uygulamalar kutucuğu güncelleme bulunmadığında “Hepsi güncel” der.
- **Genel Bakış:** Yalnızca bir ölçüm gösteren kutucuklar (CPU, bellek, disk, ağ, güç, sistem) artık ölçüme tıkladığında kendi sayfalarını açıyor, her başlığın yanındaki ok her zaman görünür ve ipucu kutucuğun açtığı sayfanın adını söyler (CPU Sistem İzleme’yi, Temizlik Disk Yöneticisi’ni açar). Uyanık Tut, iki kez çalışan bir uygulamayı tek kez listeler.

### Changed
- **Sistem İzleme:** “Canlı · 2 sn” rozeti kalktı (yalnızca “Duraklatıldı” gösterilir) ve Sistem kartı kaldırıldı, çünkü üstündeki kutucuklar bu değerleri zaten gösteriyor.
- **Sistem İzleme:** Sayfanın artık üç sekmesi var: Genel, İşlem Gücü ve Görev Yöneticisi. Görev Yöneticisi Araçlar’dan çıkıp bu sayfanın bir sekmesi oldu (⇧⌘T onu hâlâ açar; “son ziyaret edilen” olarak kaydedilmiş Görev Yöneticisi de orada açılır).
- **Ayarlar:** Açılışta açılan sayfa tek bir Sistem İzleme sekmesi olabilir. Sabit bir sayfa artık her zaman ilk sekmesini açar; “Son açık sayfa” sekmeyi de geri getirmeye devam eder.
- **Genel Bakış:** CPU ve Bellek kutucukları, en son hangi sekme açıksa onu değil, eşleşen Sistem İzleme sekmesini açar.

### Fixed
- **Görev Yöneticisi:** Ada göre arama artık sistem diline bağlı değil (Türkçe bir Mac’te “image”, “Image Capture”ı bulmuyordu), ada göre sıralama büyük/küçük harfi yok sayar ve sağ tık, menüsünü (sonlandır, zorla sonlandır, Finder’da göster, PID’yi kopyala) önceden seçili satır için değil imlecin altındaki satır için kurar.
- **Disk Temizleyici:** Tam Disk Erişimi zaten açıkken, okunamayan yerlerle ilgili not artık onu yeniden istemiyor. Artık macOS’un bu yerleri Spotlight dizini ve bazı sistem önbellekleri gibi her uygulamadan koruduğunu söylüyor.
- **Disk Temizleyici:** Bir simülatör çalışırken simülatör aygıt verilerini sıfırlamak artık ham bir araç hatasıyla başarısız olmak yerine neyin kapatılması gerektiğini söyleyen açık bir mesajla durur.
- **Disk Temizleyici:** Tarama sürerken kaybolan bir dosya artık okunamayan bir yer olarak sayılmıyor.
- **Görev Yöneticisi:** Alt bilgi, CPU sütunu ipucu ve menü çubuğundaki en yoğun CPU listesi artık süreç CPU’sunun nasıl ölçüldüğünü söylüyor. Varsayılan olarak %100 tüm Mac’tir; yani 16 çekirdekli bir Mac’te tek bir yoğun çekirdek yaklaşık %6 görünür; alt bilgi önceden bunun tersini (çekirdek başına) iddia ediyordu.
- **Genel Bakış:** Sağlık rozeti artık menü çubuğundaki Sağlık öğesiyle aynı raporu kullanıyor; böylece bellek baskısı, süren bir yük ya da az boş disk alanı olan bir Mac birinde “iyi durumda”, ötekinde uyarı olarak görünmüyor. Rozete tıklamak Sistem İzleme’yi açar; Disk çubuğu %10’un altında boş alanda turuncuya, %5’in altında kırmızıya döner; kapasiteyle ilgili olmayan çubuklar renklerini korur.
- **Görev Yöneticisi:** Süreç CPU’su artık Görev Yöneticisi’nin ya da menü çubuğu listesinin kapalı kaldığı süreyi ortalamaya katmıyor; kapanmadan önceki liste de yeniden açıldığında geçerli toplamın yanında artık gösterilmiyor.
- **Genel Bakış:** Hızlı Ayarlar’daki Gizli dosyalar anahtarı artık MacPocket öne geldiğinde Finder’ın ayarını yeniden okuyor; böylece Terminal ya da ⇧⌘. değiştirdikten sonra eski bir durum göstermiyor; ayar kaydedilemediğinde ya da Finder yeniden başlatılamadığında da sessizce eski hâline dönmek yerine bunu söylüyor.
- **Genel Bakış:** Kutucuklar veri gelmeden önce ne demek istediklerini söylüyor (“0 çekirdek” yerine “Ölçülüyor…”, Temizlik için “Henüz taranmadı”, bir tireyi gösteren ok yerine tek bir tire); boş bir çubuk boştur, Temizlik kutucuğu taramasının ne kadar eski olduğunu gösterir, devre dışı düğmeler nedenini söyler; VoiceOver çubukları değerleriyle, Uyanık Tut düğmelerini de “∞” yerine “30 dakika” ya da “Süresiz” diye okur.

### Security
- **Ayrıcalıklı yardımcı:** Bir sürüm derlemesinin yardımcısı, kendi imzası bir Apple ekibi taşımadığında, herhangi bir yerel sürecin sahiplenebileceği uygulama paket kimliğine tek başına güvenmek yerine artık hiçbir istemciye hizmet vermiyor. Geliştirme derlemeleri değişmedi.

## 1.1.0 — November 30, 2026

### Features
- **Performans:** Yeni Performans sayfası CPU’yu, GPU’yu, belleği ve diski insanların karşılaştırabileceği standart birimlerle ölçer: EEMBC CoreMark (tek çekirdek ve tüm çekirdekler), LZFSE sıkıştırma ve SHA-256; Metal üzerinden FP32/FP16 TFLOPS, GPU bant genişliği ve SGEMM; STREAM bant genişliği ve rastgele erişim gecikmesi; tek çalıştırmada dahili SSD’de ve seçtiğin harici sürücülerde CrystalDiskMark’ın SEQ1M/RND4K profilleri. Her sonuç doğrulanır, referans bir Mac’e göre MacPocket Puanı olarak puanlanır, geçmişe kaydedilir ve önceki çalıştırmalarla karşılaştırılır; sonuçlar metin olarak kopyalanabilir ya da JSON olarak kaydedilebilir. Pille, Düşük Güç Modu’nda, ısınmışken ya da bellek baskısı altında yapılan çalıştırmalar işaretlenir, çünkü bu koşullar sayıları düşürür. `macpocket-probe benchmark` olarak da kullanılabilir.
- **Performans:** Her sürücü nasıl bağlandığını gösterir: Apple dahili SSD, Thunderbolt 3/4/5 ya da USB (bağlantı hızıyla), kasanın adı, sürücünün anlaştığı PCIe bağlantısı ile sürücünün ve kasasının desteklediği bağlantı ve kuramsal üst sınır; eski bir kasada PCIe 3.0’da çalışan bir PCIe 4.0 SSD gibi bir darboğazı da açıklar. Sonuçlar, bir sürücünün bağlantının ne kadarına ulaştığını gösterir. `macpocket-probe disk-connection` olarak da kullanılabilir.
- **Performans:** Stres testi CPU’yu, GPU’yu ve belleği 1 ile 60 dakika arasında canlı hızlar, sıcaklık, fan ve güçle birlikte yükler; performansın ne kadar kararlı kaldığını bildirir, ayrılan belleği hatalı okumalara karşı denetler ve kritik ısıda, bellek baskısında ya da düşük pilde kendiliğinden durur. `macpocket-probe stress` olarak da kullanılabilir.
- **Disk Yöneticisi:** Yeni sayfa her disk işini üç sekmede bir araya getirir: Genel Bakış, Disk Temizleyici ve Alan Haritası. Temizlik ve Disk Analizi sayfalarının ve disk araçlarının yerini alır; kaydedilmiş açılış sayfaları, Kısayollar, menü çubuğu bağlantıları ve komut çubuğu girdileri eşleşen sekmeyi açar.
- **Disk Yöneticisi:** Genel Bakış her sürücüyü boş alan, bağlantı, bağlantı darboğazı, SSD sağlığı ve sıcaklıkla tek bir kartta gösterir; bağlı olmayan bölümleri bağlar, sürücüleri güvenle çıkarır ve bir sürücüyü meşgul tutan uygulamaları listeler. Alan dökümü APFS kapsayıcısını okur; böylece sistem, anlık görüntü ve temizlenebilir alan ayrı gösterilir ve her kategori temizleyicide ya da haritada açılır.
- **Disk Temizleyici:** macOS’un Sistem Verisi olarak bildirdiği alanı açıklar: önbellekler, günlükler, simülatörler, yedekler, derleme klasörleri, kapsayıcı görüntüleri, paket yöneticisi önbellekleri, uygulama başına önbellekler ve eski indirmeler tek tek ölçülür; her birinin bir güvenlik düzeyi, kaldırmanın neye mal olduğu ve çalıştırdığı komutların tam hâli vardır. Tek bir düğme şu anda kaldırılması güvenli olanı temizler; uygulaması açık olan ya da parola gerektiren satırlar atlanır ve nedeni gösterilir.
- **Disk Temizleyici:** Son sonuçlar açılışlar arasında saklanır; böylece sekme taramadan anında açılır. Otomatik temizlik ve Kısayollar ile temizlik yalnızca bilinen güvenli öğelere dokunur, asla parola istemez ve uygulama başına önbellekleri asla kapsamaz.
- **Alan Haritası:** Bir klasörün ya da sürücünün tek taraması bir ağaç haritasını, büyük, eski ve kopya dosya listelerini ve bir klasör görünümünü besler; seçim hepsinde ortaktır. Tıklamak bir kutucuğu seçer, çift tıklamak bir klasörü açar ya da bir dosyayı Hızlı Bakış ile önizler. Kopyalar içeriğe göre karşılaştırılır ve her zaman bir kopya korunur; `.git` ya da `node_modules` gibi geliştirici klasörlerindeki dosyalar asla kopya olarak önerilmez.

### Improved
- **Disk Yöneticisi:** Her sekme tek bir tarama durumu satırını, tek bir boş durumu ve tarama düğmesi için tek bir yeri paylaşır; ⌘R yeniden tarar, Esc durdurur ve yerleşim 960 noktalık bir pencereye sığar. Harita, listeler ve rozetler VoiceOver ile ve klavyeyle okunabilir; büyük haritalar üzerinde gezinirken akıcı kalır.

### Fixed
- **Disk Yöneticisi:** SSD sağlığı ilk ölçümden sonra görünür kalır.

### Removed
- **Araçlar:** Artık Alan Haritası’nın kapsadığı Benzer Görseller ve Dosyalar kategorisi.

### Security
- **Disk Yöneticisi:** O ayar açıksa Disk Temizleyici’den ya da Alan Haritası’ndan silmek Touch ID ya da parola ister. Bir silme planı çalışmadan hemen önce yeniden denetlenir: aynı adlı daha yeni bir indirme gibi taramadan bu yana değişen bir öğe yerinde bırakılır; Çöp Sepeti’ni boşaltan bir plan, Çöp Sepeti’ne Taşı kipinde bile kalıcı olduğunu söyler.

## 1.0.1 — November 27, 2026

### Features
- **SSH Yöneticisi:** Hostları ve anahtarları başka bir Mac’ten tek adımda içe aktar. Kopyalanmış bir `~/.ssh` klasörünü ya da bir config dosyasını (yerel ya da iCloud Drive’da) seç; bir şey değişmeden önce bir inceleme sayfası yeni hostları, anahtarları ve uyarıları listeler. `Include` ile eklenen hostlar config’e birleştirilir, anahtarlar yalnızca sahibine açık izinlerle kopyalanır ve var olan bir dosyanın üzerine asla yazılmaz.
- **SSH Yöneticisi:** “Sistem ssh’ında Etkinleştir”, iCloud Drive gibi başka bir yerde tutulan bir config’i Terminal’in, VS Code Remote-SSH’in ve git’in görmesini sağlar. Bir inceleme sayfası `~/.ssh/config` dosyasındaki değişikliğin tam hâlini (bir `Include` satırı) ve eklenecek `known_hosts` girdilerini gösterir; değişen dosyalar önce yedeklenir, sembolik bağlantılı bir `~/.ssh` ya da config korunur.

### Improved
- **SSH Yöneticisi:** Başıboş bir karakter gibi ssh’in okuyamadığı satırlar, kaydetmeden önce satır numarasıyla bir uyarı gösteriyor.
- **SSH Yöneticisi:** iCloud Drive’da duran ve henüz indirilmemiş bir config, yeni boş bir dosya olarak önerilmek yerine indirilir ve açıklanır.
- **SSH Yöneticisi:** Şerit ve araç çubuğu düğmeleri doğal genişliklerini korur; böylece etiketler dar pencerelerde artık sıkışmıyor.

### Fixed
- **Dil:** İlk açılış, her zaman Türkçe açılmak yerine macOS dil sırasını izler; ne İngilizce ne Türkçe olan bir sistem dili İngilizceye döner.
- **Yükleyici:** Disk görüntüsü penceresi macOS 27’de görselinin tamamını yeniden gösteriyor, simge etiketleri artık kart kenarlarına çarpmıyor ve yönergeler önce İngilizce, altında Türkçe yer alıyor.

### Security
- **SSH Yöneticisi:** Bir özel anahtar başka kullanıcılar tarafından okunabildiğinde (ssh böyle anahtarları reddeder) hostlar uyarır ve tek tıkla izin düzeltmesi önerir; bir özel anahtar bulutla eşzamanlanan bir klasörde durduğunda da uyarır.

## 1.0.0 — November 27, 2026

İlk herkese açık sürüm. MacPocket artık MIT Lisansı altında açık kaynak.

### Features
- **Proje:** Kaynak kodu, katkı rehberi, güvenlik politikası ve mimari belgeleri herkese açık.

### Improved
- **Ağ Hızı:** Test artık süresi boyunca çalışan iş parçacıklarını meşgul etmiyor.

### Changed
- **Ana pencere:** Pencere, Genel Bakış’ı yeniden boyutlandırmadan dört sütunda gösteren bir boyutta açılır.
- **Hava Durumu:** Tahminler yalnızca herkese açık sağlayıcılardan gelir: anahtarsız Visual Crossing, MET Norway ve Open-Meteo; kendi ücretsiz API anahtarınla WeatherAPI.com, Pirate Weather, OpenWeather ve Tomorrow.io. Kaldırılan kaynağın kaydedilmiş seçimi Visual Crossing’e döner.

### Fixed
- **Fan kontrolü:** Sıcaklık sensörü beş saniye boyunca okunamazsa fanlar denetimsiz çalışmak yerine macOS’a geri bırakılır.
- **Fan kontrolü:** Başarısız olan bir fan bırakma işlemi unutulmak yerine her saniye yeniden denenir; başarısız ilk istek de tanılama kilidini artık açık bırakmıyor.
- **Port Yöneticisi:** Takılan bir `lsof` artık sayfayı kilitlemek yerine 15 saniye sonra zaman aşımına uğruyor.
- **Komutlar:** Aynı anda zaman aşımına uğrayan çok sayıda komut artık birbirini geciktirmiyor; arka planda bir alt süreç bırakan bir komut çıktısını hemen döndürür.
- **Temizlik:** Yönetici yetkisiyle silme zaman aşımına uğradığında ya da iptal edildiğinde, sonuç her şeyi başarısız saymak yerine gerçekten silineni listeler.

### Removed
- **Hava Durumu:** Önceki üçüncü taraf hava durumu bağlantısı.

### Security
- **AI Kullanımı:** Adlandırılmış kanal olan ya da 256 KiB’den büyük Codex oturum açma dosyaları reddedilir; sonlandırma isteğini yok sayan bir oturum açma komutu iki saniye sonra zorla kapatılır.
- **Fan yardımcısı:** Yardımcı, istemcisini yalnızca adıyla tanımlayabildiğinde bir hata kaydı yazılır.
- **Temizlik:** Yönetici yetkisiyle silme; sistem klasörlerini, ana klasörü ve onun Library klasörünü yalnızca önceki denetimlerin ardında değil, kendi başına da reddeder.

## 0.5.1 — November 23, 2026

### Changed
- **Sürüm:** 0.5.0’daki tüm değişiklikler (Liquid Glass ayarı, Uygulamalar’daki Kalıntılar sekmesi, tutarlı sayfa yerleşimi, fan ve ağ yardımcısı düzeltmeleri) ilk kez bu sürümle geliyor. Aşağıdaki 0.5.0 değişikliklerine bak.

### Fixed
- **Genel Bakış:** Genel Bakış › Hızlı Ayarlar’da satır adları iki kez gösteriliyordu.
- **Komut Çubuğu:** Komut Çubuğu, Erişilebilirlik Klavyesi’nden, Anahtar Denetimi’nden ya da betiklerden gelen Return ve Esc’yi yok sayıyordu. Artık seçili komutu çalıştırıp paneli kapatıyor.

## 0.5.0 — November 23, 2026

### Features
- **Liquid Glass:** Ayarlar › Görünüm › Malzeme altında yeni bir ayar. Açıkken sekmeler, arama alanları, düğmeler ve yüzen paneller Liquid Glass ile çizilir; kapalıyken MacPocket’in kendi denetimleri opak, düz yüzeyler kullanır.
- **SSH Yöneticisi:** SSH Yöneticisi de Liquid Glass ayarını izler.
- **Bağlantı Tanılama:** Ağ Yönetimi’nin ilk sekmesi. Modem, internet (1.1.1.1) ve DNS ayrı ayrı ölçülür, bağlantı yolundaki hatalı halka işaretlenir ve önerilen eylem belirtilir. Ping yalnızca düğmeye basıldığında çalışır. `macpocket-probe connection`.
- **İnternet kesintileri:** MacPocket açıkken bağlantı kopmaları kaydedilir (5 saniyeden kısa kopmalar sayılmaz). Bağlantı koptuğunda ve geri geldiğinde isteğe bağlı bildirimler alınabilir.
- **Kenar çubuğu araması:** Tüm sayfalarda, araçlarda ve ağ sekmelerinde Türkçe karakterleri yok sayan arama; ⌥⌘F ile kullanılabilir.
- **Son açık sayfa:** Ayarlar › Genel › Açılışta açılacak sayfa altında “Son açık sayfa” seçeneği. Araç ve ağ sekmesi de hatırlanır.
- **Kısayollar ve Spotlight:** “MacPocket Sayfası Aç” ve “Bağlantıyı Tanıla” eylemleri.
- **Yardım menüsü:** Boş “Yardım kullanılamıyor” öğesinin yerini MacPocket Yardımı, Değişiklik Günlüğü ve Sorun Bildir aldı.
- **Ağ Yönetimi:** Ağ Trafiği, Wi-Fi Analizi, Yerel Ağ, Ağ Hız Testi, Port Yöneticisi, Hosts Dosyası ve İnternet Kontrolü kenar çubuğunda sekmeli tek bir sayfa olarak görünür. Yalnızca seçili sekmenin aracı çalışır.
- **İstatistik Çubuğu:** Gruplu yerleşimde her modül grupta kalabilir ya da ayrıca kendi menü çubuğu öğesini alabilir (modül ayarlarında Yerleşim, listede sağ tık).
- **Fan kontrolü:** Uygulama güncellendiğinde yardımcı kendini yeniden başlatır ve elle ayarlanan fan hızları yeniden gönderilir.

### Improved
- **Fan kontrolü:** Kart “okunuyor”, “okunamadı” ve “fan yok” durumlarını ayırır, istekler 10 saniye sonra vazgeçer ve kayıt bozulduysa “Yardımcıyı Yeniden Kur” önerilir.
- **Erişilebilirlik:** Yalnızca simgeden oluşan düğmelerin ve menülerin VoiceOver adları var; tıklanarak seçilen satırların klavye ve VoiceOver eylemleri var. Hosts satırı onay kutuları satır adıyla okunur. Temizlik kategorisi onay kutuları ve Yerel Ağ aygıt satırları artık yerel düğmeler: klavyeyle odaklanabilir, Boşluk/Return ve VoiceOver ile seçilebilir.
- **Erişilebilirlik:** Çalışan uygulamanın erişilebilirlik ağacı 54 sayfada tarandı; uygulamaya ait adsız etkileşimli öğe kalmadı.
- **Bağlantı Tanılama:** Ping sonucu, ortalama yerine üç yanıtın ortancasıyla değerlendirilir ve DNS iki kez ölçülür. Tek bir geciken yanıt artık hızlı bir bağlantıyı “yavaş” göstermiyor.
- **Menü Çubuğu Düzenleyici ve SSH:** Düz metin alanları diğer sayfalardaki arama alanlarıyla uyumlu.
- **Sayfa düzeni:** İkincil düğmeler artık birincil gibi görünmüyor. Tek bir anahtar boyutu var, anahtarlar ayar satırlarının sonunda duruyor ve simge kutuları her rol için tek boyut kullanıyor. Ayar formları başlığın altında hizalanıyor; İnternet Kontrolü, Kablo Etki Haritası ve Menü Çubuğu Düzenleyici kartları sayfa genişliğini kaplıyor.
- **Genel Bakış:** Kutucuklar büyüyen bir üzerine gelme efekti yerine modül renginde bir vurgu kullanır. Hızlı İşlemler ve Ekran Görüntüsü de aynı stili kullanır.
- **SSH Yöneticisi:** SSH Yöneticisi diğer sayfalarla aynı simge kutusunu kullanır.

### Changed
- **Sayfa düzeni:** Her sayfa artık aynı sırayı izliyor: başlık, özet, tam genişlikte bölüm sekmeleri, içerik (Disk Analizi, Ağ, Uygulamalar, Araçlar ve Disk Röntgeni dahil).
- **Görünüm:** Yeni kurulumlar tek renkli simgelerle başlar.
- **Uygulamalar:** Uygulama Kalıntıları artık Uygulamalar sayfasının üçüncü sekmesi (aramadan ve Komut Çubuğu’ndan da ulaşılabilir).
- **Uygulamalar:** macOS ile gelen ve silinemeyen uygulamalar artık listelenmiyor. App Store’dan kurulan ya da ayrıca indirilen Apple uygulamaları (Xcode, Compressor ve diğerleri) artık kaldırılabiliyor; kilit yalnızca Sistem Bütünlüğü Koruması’nın gerçekten koruduğu uygulamalara uygulanır.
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
- **Uygulamalar:** Uygulama kaldırılırken macOS silmeyi reddettiğinde (Uygulama Yönetimi, root’a ait dosyalar içeren paketler), paketler artık yönetici parolasıyla kalıcı olarak siliniyor. Çöp Sepeti kipi ne yapılacağını açıklar; uygulama, ağır uygulamaların kapanması için 15 saniye bekler.
- **Disk Röntgeni:** Sayfa her ziyarette yeni bir tam disk taraması başlatıyor ve öncekini arka planda çalışır bırakıyordu; bu da birkaç ziyaretten sonra uygulamayı donduruyordu. Sonuçlar artık korunuyor ve son tarama zamanı gösteriliyor.

### Removed
- **Araçlar:** Güncelleme Merkezi ve Çalışma Alanları kaldırıldı. Kaydedilmiş yerleşimler ve depo bağlantıları açılışta silinir; kullanılmayan çeviriler temizlendi.
- **Araçlar:** Ekran Süresi, Makrolar, Metin Kısayolları, Odak Oturumu, macOS Araçları, Destek Raporu ve Gizlilik Denetimi; arka plan servisleri ve menü çubuğundaki Odak modülüyle birlikte kaldırıldı. Kaydedilmiş verilere dokunulmaz; çöken bir odak oturumunun geride bıraktığı değişiklikler bir kez geri alınır.
- **Kenar çubuğu:** Logo ve slogan kenar çubuğundan kaldırıldı.
- **Güç Merkezi:** Enerji Ayarları ve Güç Raporları düğmeleri başlıktan kaldırıldı. Ayarlar sekmesinde ve Araçlar › Sistem Raporları altında duruyorlar.
- **İstatistik Çubuğu:** Önizlemedeki 1×/1.5×/2× seçicisi kaldırıldı.

## 0.4.0 — November 19, 2026

### Features
- **Menü çubuğu simgeleri:** Yeni “Simge ve değer” stili.
- **Menü çubuğu açılır paneli:** Özet sekmesi (sağlık puanı, CPU/bellek/disk/ağ kutucukları, son olaylar) varsayılan ilk sekme.
- **Menü çubuğu açılır paneli:** Pano geçmişi açıkken görünen Pano sekmesi arama, tür süzgeci, öndeki uygulamaya tıklayarak yapıştırma ve sabitleme sunar.
- **Menü çubuğu açılır paneli:** Sağlık sekmesi “Mac’im neden yavaş?” sorusunu süren yük, bellek baskısı, takas, ısı ve dolmakta olan disk üzerinden, her biri için tek tıklık bir çözümle yanıtlar.
- **Menü çubuğu açılır paneli:** Olaylar sekmesi uyku/uyanma, ağ kopmaları, ısınma, bellek baskısı ve disk bağlama/çıkarma olaylarını listeler.
- **Menü çubuğu açılır paneli:** Başlatıcı sekmesi sık kullanılan uygulamaları, klasörleri, dosyaları ve bağlantıları tutar.
- **Menü çubuğu açılır paneli:** Disk sekmesi, diskin ne zaman dolacağını son haftanın eğilimine göre tahmin eder. Süreç listeleri sağ tık menüsünden Çık, Zorla Çık ve Finder’da Göster sunar.

### Improved
- **Menü çubuğu simgeleri:** Çizimler ekranın piksel ızgarasına oturur (Retina olmayan ekranlarda da keskin). Değerler menü çubuğu saatinin yazı tipini kullanır; küçük metinler en az 10 pt.
- **Menü çubuğu simgeleri:** Uyarı ve vurgu renkleri yalnızca değeri ve grafiği boyar; simge ve etiket menü çubuğunun rengini korur. Dikkat noktası öğenin genişliğini değiştirmez. Gruplu simgeler yeniden çizildi.
- **Menü çubuğu açılır paneli:** İçerik anında değişir. Sekmeler kalın bir simgeyi ve adı yan yana gösterir; seçili sekme vurgu rengiyle öne çıkar. Sekme çubuğu sığmadığında kaydırılır.
- **Menü çubuğu açılır paneli:** Açık ve koyu görünümde, arkasındaki pencereden bağımsız olarak macOS Ayarları’ndaki gibi temiz bir arka plan ve kartlar kullanır. Metinler yalnızca macOS yazı stillerini kullanır (en az 10 pt).
- **Performans:** Ana pencere kapalıyken son sayfası artık arka planda çizilmiyor; süreç listesi de her ölçümde süreç yollarını yeniden okumuyor. Çalışan uygulamalar listesi yalnızca bir uygulama açıldığında ya da kapandığında güncellenir; sıcaklık sensörleri en fazla 5 saniyede bir okunur.
- **Performans:** Menü çubuğu, pencere kapalıyken %2,0 yerine %0,5, açılır panel açıkken %3,1 yerine %1,4 CPU kullanıyor (geliştirme derlemesi, ortanca ölçüm).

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
- **Disk Röntgeni:** “Sistem Verisi”ni öğe öğe ayrıştıran yeni bir araç. Xcode’u, simülatör çalışma ortamlarını ve aygıtlarını, paket yöneticilerini, geliştirici araç zincirlerini, AI modellerini (Ollama dahil), günlükleri, geçici dosyaları, Docker’ı, sanal makineleri, iOS yedeklerini, Android SDK’yı, uygulama önbelleklerini, proje derleme klasörlerini ve açıklanamayan büyük klasörleri (sahibi olan uygulamayla birlikte) ölçer. Her öğe Güvenli, İncele ya da Elle olarak sınıflandırılır.
- **Disk Röntgeni:** Silmeden önce yapılacak işlemlerin tam hâli gösterilir ve kopyalanabilir. “X GB boşalt” en az endişe verici seçimi yapar. Geçmiş, eğilimler, büyüme uyarıları ve “silindi ve geri geldi” öğeleri bu Mac’te tutulur.
- **Disk Röntgeni:** “Silmek yerine küçült”, şeffaf APFS sıkıştırmasını kullanır (doğrulanmış, atomik değiş tokuş). Doğrulanmış arşivleme ve geri yükleme de var.
- **Disk Röntgeni:** Küçük ve orta boy widget’lar, bir menü çubuğu öğesi, Kısayollar eylemleri (boyutu al, güvenli öğeleri temizle), isteğe bağlı harici disk projeleri, çıkışta simülatörleri kapatma ve bir bildirimden sayfaya gitme.
- **Disk Röntgeni:** İsteğe bağlı günlük tarama, az alan uyarısı, haftalık özet ve haftalık güvenli otomatik temizlik. `macpocket-probe system-data [--json | free <GB> | clean [--apply]]`.
- **Uyanık Tut:** “Boşta kalınca ekranı kapat, Mac uyanık kalsın” ayarı (1–30 dk) ve koşullu uyanık tutma için süre listesinde “7 gün (en uzun)”.
- **Uygulamalar:** Tek onaylı tek bir “Tamamen Kaldır” düğmesi, uygulamayı ve bulunan tüm ilişkili dosyaları (kullanıcı verileri dahil) kalıcı olarak siler. Uygulama kapandıktan sonra plan yeniden taranır; kapanırken yazılan dosyalar da silinir. Sistem dosyaları ve root’a ait öğeler için tek bir yönetici parolası istenir.
- **Uygulamalar:** Kaldırma planı artık Group Containers, Application Scripts, çerezler, ByHost tercihleri, LaunchAgents, /Library altındaki yardımcılar/servisler ve uygulama adıyla eşleşen Application Support klasörlerini de buluyor.

### Improved
- **Disk Röntgeni:** “Küçült” artık dosya dosya çalışıyor; klasör içindeki sabit bağlantıları korur ve her kopyayı doğrular. Yalnızca en büyük dosya kadar boş alana ihtiyaç duyar, klasörde bir derleme aracı (cargo, xcodebuild vb.) çalışıyorsa reddeder ve tasarrufu önceden gerçek bir örnekten tahmin eder. 188 GB’lık bir Rust `target` klasörü 63,8 GB’a küçüldü.

### Changed
- **Silme:** Temizlik, Space Lens, Dosya Araçları, Uygulama Kalıntıları ve Kaldırma artık öğeleri varsayılan olarak kalıcı siliyor ve alan hemen boşalıyor. Her ekrandaki “Silme kipi” menüsünden bunun yerine Çöp Sepeti’ne taşımayı seçebilirsin. Çöp Sepeti yine ayrı bir onayla boşaltılır.

### Security
- **Tam Disk Erişimi:** Temizlik, Disk Analizi, Kaldırma ve Kalıntılar ekranlarında izin eksikken bir uyarı kartı görünür. Kart Sistem Ayarları’nı ve sürükle-bırak kartını açar, izin verildikten sonra yeniden başlatmayı önerir. Kurulum sihirbazındaki açıklama bu kullanımları anlatır.

## 0.2.0 — November 11, 2026

### Features
- **İstatistik Çubuğu:** Canlı önizlemeli (açık/koyu menü çubuğu, 1×–2× yakınlaştırma), sürükleyerek sıralanan modül listeli ve her modül için ayrı seçenekleri olan bir sayfa. Seçenekler arasında gerçek çizimlerle bir stil galerisi, grafik türü (çubuk/çizgi/alan) ve genişliği, yazı boyutu, etiket konumu ve hizası, sabit vurgu rengi ve bağımsız sıralanan bir eşik düzenleyici var.
- **İstatistik Çubuğu:** Yeni stiller: yatay çubuk ve halka; gruplu simge için üç çubuk ve canlı grafik.
- **Saat:** Dünya saatleri olan yeni bir modül (açılır panelde şehir listesi).
- **Menü çubuğu değerleri:** CPU yük ortalaması, takas kullanımı ve güç tüketimi (W).
- **Görünüm:** Ayarlar › Görünüm’deki bir menüden seçilebilen on yedi renk teması (MacPocket, Midnight, Tokyo, Ocean, Mint, Forest, Nord, Solarized, Gruvbox, Sunset, Cherry, Coffee, Sand, Rose, Purple, Dracula, Graphite: yüzey ve vurgu renkleri). Her temanın kontrastı bir testle doğrulanır.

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
- **Uyanık Tut:** Açıkken dolu bir fincan ve kalan süreyi gösteren yeni bir menü çubuğu modülü. Hazır süreler, ekranı açık tutma ve otomasyon durumu paneldedir.
- **Odak:** Kalan süreyi ve ilerlemeyi gösteren yeni bir menü çubuğu modülü. Süre seçimi, başlatma/bitirme, bugünün süresi ve seri paneldedir.
- **Bluetooth pilleri:** Pili ilk bitecek aksesuarı eşiğe göre renklendirerek gösteren yeni bir menü çubuğu modülü.
- **Parlaklık ve gece modu:** Ana ekran parlaklığını gösteren yeni bir menü çubuğu modülü; her harici ekran için bir kaydırıcı, gece modu durumu, gün doğumu/gün batımı ve duraklatma sunar. Dört yeni modülün hepsi Ayarlar › Menü Çubuğu’ndan etkinleştirilir ve her yerleşimde kendi öğesi olarak görünür.
- **Hava Durumu:** Saat kartı ayrı bir ayrıntı sayfası açar. Kaynak sağladığında yağış olasılığını/miktarını/şiddetini, hissedilen sıcaklığı, nemi, rüzgârı/hamleyi/yönü, basıncı, bulutluluğu, görüş mesafesini, UV’yi ve çiğ noktasını gösterir. 1/3/6/12 saatlik yağış dönemleri korunur; eksik alanlar sıfırla doldurulmaz.
- **Hava Durumu:** Panelde büyük bir sıcaklık/durum gösterimi, sıkı bir nem-rüzgâr-basınç satırı, kaydırılabilir saatlik tahmin ve ortak ölçekte günlük sıcaklık çubukları var. Konum ve kaynak ayarları ayrı bir görünüme taşındı; seçili kaynak ve yenileme altta kalır. Boş konum, yükleniyor, hatalar, eksik anahtar ve ayrıntılı tahmin olmaması için ayrı durumlar eklendi.
- **Hava Durumu:** Ücretsiz erişimli 11 seçenekten istediklerin kaynak sepetine eklenebilir; menü çubuğu yalnızca seçili kaynağı sorgular. Visual Crossing, MET Norway ve Open-Meteo anahtar gerektirmez; ECMWF IFS/AIFS Single, GFS ve ICON ayrı model seçenekleridir.
- **Hava Durumu:** WeatherAPI.com, Pirate Weather, OpenWeather’ın ücretsiz anlık hava/5 günlük tahmin uç noktaları ve Tomorrow.io kişisel bir API anahtarıyla çalışır. Sağlayıcıya özgü önbellek, kalıcı seçim, kota/erişim hataları ve kapsam bağlantıları eklendi; mevcut kullanıcıların iStat bağlantısı ilk seçim değişikliğine kadar korunur.
- **Kaldırma:** Kaldırma planı uygulamayı, önbellekleri/günlükleri ve kullanıcı verilerini ayrı gruplarda gösterir. Grup seçimi, Finder’da Göster ve kalıcı bir seçim özeti eklendi; kullanıcı verileri varsayılan olarak seçili değildir.

### Improved
- **Alt+Tab paneli:** Kapanış solması pencere sunucusuna devredildi ve panel kapanırken artık yeniden çizilmiyor. 24 pencere ve kapanış animasyonu açıkken panel 383–443 ms yerine 5–7 ms’de kapanır.
- **Alt+Tab paneli:** Seçim animasyonu yalnızca tek bir çerçeveyi kaydırır; kart içerikleri animasyonsuz değişir. Kartlar yalnızca kendi girdileri değiştiğinde yeniden hesaplanır.
- **Arayüz güncellemeleri:** Güç, Temizlik, Uygulamalar, Yerel Ağ, Hava Durumu, Ekran Süresi ve Ses Mikseri ekranları ile ana model Observation’a geçti; böylece ekranlar yalnızca okudukları bir değer değiştiğinde yenilenir. Güç genel bakış kartları yalnızca kendi verileriyle sınırlı; uygulama dili sabitlendiğinde yerelleştirilmiş metinler bir önbellekten okunur.
- **AI kota görünümü:** Oturum ve haftalık yüzdeler daha büyük ve yan yana; modele özgü sınırlar tam genişlikte gösterilir. Yinelenen hesap yüzdesi kaldırıldı; düşük/dolu kota uyarıları ve açık sıfırlanma saatleri eklendi. Menü paneli aynı anda daha çok hesap gösterir; açık temada metin ve çubuk kontrastı güçlendirildi.
- **Pano geçmişi:** JSON üretimi ve atomik disk yazımları sıralı bir arka plan kuyruğuna taşındı. Yazma sırasında gelen değişiklikler en son duruma birleştirilir; daha eski bir yazmanın tamamlanması daha yeni değişiklikleri kaydedilmiş olarak işaretlemez.
- **Pano geçmişi:** Son kayıt çıkışta korunur; silme ya da diskte saklamayı kapatma bekleyen yazmadan sonra tamamlanır. Geç gelen bir hata yanıtı başarılı bir yeniden denemeyi geçersiz kılamaz; diskte saklama tercihi pano yakalama kapalıyken de uygulanır.
- **Pano geçmişi:** İçerik değişmedikçe kayıt zamanlanmaz; çıkış/modül durdurma çağrısı arşivi yeniden yazmaz. Henüz yüklenmemiş geçmiş, boş bellek içi durumla kaydedilmez.
- **Pano geçmişi:** Gerçek değişiklikler mevcut gecikmeli kayıtla saklanır; başarısız bir kayıt yeniden denenebilir. Diskte saklama yeniden açıldığında bellekteki geçmiş ve görüntüler kaydedilir; her şeyi silmek boş bir arşivi yeniden oluşturmaz.
- **Pano araması:** Araç sayfası ve hızlı panel, geçmiş değiştikçe arayüz iş parçacığı dışında hazırlanan ortak bir bellek içi dizini sorgular. Yazarken 120 ms gecikme ve eskiyen isteğin iptali eklendi; bir arama beklerken önceki sonuç Enter ya da kısayolla yapıştırılmaz.
- **Pano araması:** Türkçe harf dönüşümü, kaynak uygulama, tür süzgeci ve önce sabitlenenler sıralaması korunur. Yeni bir girdi yalnızca değişen arama belgesini hazırlar; boş bir arama listeyi beklemeden gösterir.
- **Ekran Süresi:** Kartlar ve grafikler aynı gün/saat özetini paylaşır. Aynı uygulama süreleri artık gün toplamları, etkin gün sayısı, ortalama ve ölçek için tekrar tekrar toplanmıyor; önceki günle karşılaştırma aynı canlı kayıt anlık görüntüsünü kullanır.
- **Pano listesi:** Uzun metnin başlığını oluşturmak için kod, tüm metni satırlara bölmek yerine ilk boş olmayan satıra ilerler. Baştaki boş satırlar, Unicode satır sonları, boşluk kırpma ve 200 karakterlik önizleme korunur; başlık hazırlanırken uzun günlük metninin görünmeyen kalanı yeniden bölünmez.
- **Uygulama Kalıntıları:** Eşleştirme, her aday için kurulu tüm uygulamaları dolaşmak yerine adayın tam adını ve uygulama kimliklerini nokta/tire sınırlarında bir kümede arar. Büyük/küçük harf, yardımcı uygulama sınırları ve aynı geliştirici uyarısı korunur; aynı önekli farklı uygulamalar gizlenmez.
- **USB Çıkarma:** Sayfa, her üç saniyede bir `diskutil` çalıştırmak yerine Disk Arbitration değişiklik bildirimleriyle yenilenir. Takma/çıkarma, bölüm ve bağlama noktası/ad değişiklikleri kısa bir gecikmeyle birleştirilir.
- **USB Çıkarma:** Sayfa kapandığında dinleyiciler kaldırılır; bir bildirim oturumu oluşturulamazsa önceki tarama yedek olarak kullanılır. Yenileme sırasında gelen bir değişiklik kaybolmaz; yeniden takılan bir diskin eski seçimi korunmaz.
- **Fan paneli:** Uygulama tarafında sıcaklık yalnızca sıcaklığa bağlı profiller için ve arayüz iş parçacığı dışında okunur. Otomatik/sabit profil için gereksiz sensör taraması kaldırıldı.
- **Fan paneli:** Gizli panel otomatik profile döndüğünde fanlar sisteme bırakılır ve döngü durur; elle profilin kalp atışı ise sürer. Bekleyen bir sıcaklık ya da hedef yanıtı eski profili yeniden uygulamaz.
- **GPU ölçümü:** Her okumada sürücünün tüm özellik tablosunu kopyalamak yerine yalnızca performans istatistikleri, model ve çekirdek sayısı okunur. GPU listesi ve değerleri her ölçümde yeniden sorgulanır; en yoğun GPU seçimi korunur.
- **Menü çubuğu geçmişi:** Sistem ve menü çubuğu geçmişi dolduğunda ekleme/kırpma tek bir güncelleme olarak yayımlanır. Her ölçüm iki yerine tek bir yayın üretir; arabellek sınırı abonelere aşılmış olarak gösterilmez.
- **Hava Durumu:** Saniyede bir arayüz yoklaması yerine düğmenin yeniden kullanılabileceği zamana tek bir bekleme zamanlanır. Kaynak/saat değişikliği ya da görünümün kapanması eski beklemeyi iptal eder; elle yeniden deneme ve API kota sınırları korunur.
- **Süreç taraması:** Görev Yöneticisi gizlendiğinde, küçültüldüğünde ya da tamamen örtüldüğünde otomatik süreç okumaları durur; pencere geri geldiğinde liste hemen yenilenir. Ana pencere açılışında ve süreç verisi kullanmayan sayfalarda gereksiz süreç taraması kaldırıldı. Açık menü çubuğu süreç paneli ile açıkça istenen rapor/port okumaları çalışmaya devam eder.
- **Canlı grafikler:** Küçük grafikler, her örnek için ayrı bir grafik öğesi oluşturmak yerine tek bir Canvas üzerinde çizilir. Yumuşak eğriler, renkli dolgu, negatif Wi-Fi ölçeği ve otomatik üst sınır korunur. Geçersiz değerler çizime katılmaz; sensör ve menü çubuğu yenileme aralıkları değişmedi.
- **Menü çubuğu paneli:** İlk açılış/kapanış ve boyut değişiklikleri için yerel animasyonlar korunur. Başka bir MacPocket simgesine tıklamak paneli kapatıp yeniden açmak yerine açık panelin içeriğini ve bağlı olduğu simgeyi değiştirir. Hareketi Azalt tercihine uyulur; dışarı tıklayarak ve Escape ile kapatma korunur.
- **Hava Durumu:** Saatlik tahmindeki görsel okların yerini çalışan önceki/sonraki düğmeleri aldı. Bir saat kartına tıklamak, kaynağın sağladığı tarih/saati ve Celsius sıcaklığı gösterir; ayrıntılar kapatılabilir. Kaydırma sınırlarında düğmeler devre dışı kalır; Hareketi Azalt tercihi korunur.
- **Kaldırma:** Kaldırma onayından sonra önce normal bir çıkış istenir. Uygulama ve paketin içindeki yardımcı süreçler kapanana kadar dosyalar taşınmaz. Kapanmayan süreçler ayrı bir zorla çıkma onayı gerektirir; hata durumunda plan açık kalır. Kapsam ve doğrulama ayrıca belgelenmiştir.

### Changed
- **Menü çubuğu ayarları:** Uyanık Tut düğmeleri Güç ve Fan panelinden, gece modu öğeleri de sağ tık menüsünden yeni modüllere taşındı; bu ayarlar için tek bir yer oldu.
- **Dağıtım:** Depo özel olduğundan indirmek GitHub erişimi gerektiriyor. Anonim Sparkle güncelleme adresine ulaşılamadığından bu sürüm Sürüm sayfasından indirilip elle kurulmalı.

### Fixed
- **Menü çubuğu paneli:** Hava durumu, AI ve diğer simgeler arasında tıklarken açma isteği kayboluyordu. Gerçek bir kapanış sırasında gelen seçim korunur, hızlı geçişte son hedef açılır ve aynı simgeye yeniden tıklamak paneli kapatır.

### Removed
- **Bluetooth pilleri:** Ayrı menü çubuğu simgesi kaldırıldı. Önceden açıksa yeni modül bir kez kendiliğinden etkinleştirilir.

### Security
- **Hava Durumu:** API anahtarları Anahtar Zinciri’nde saklanır.

## 0.1.6 — November 7, 2026

### Features
- **Alt+Tab pencere geçişi:** Animasyonlu önizleme kartları, Alt basılıyken Tab/Shift+Tab ile seçim ve Alt bırakıldığında pencereyi öne getirme.
- **Alt+Tab pencere geçişi:** Dokuz kısayol için bağımsız süzgeç/görünüm/bırakma ayarları ve özelleştirilebilir pencere eylemleri geliştirildi. Fiziksel klavye/trackpad ve tüm Space/tam ekran birleşimleri için kabul kapsamı ayrıca izleniyor; AltTab ile tam eşdeğerlik iddia edilmiyor.
- **Kablo Etki Haritası:** Seçili USB/Thunderbolt aygıtı için bağlı diskleri, açık dosyaları, yerel adresle eşleşen TCP/SSH oturumlarını ve ekran/ses etkilerini birlikte gösterir. Donanım kanıtı ile kullanıcı eşleşmeleri ayrı tutulur; araç salt okunurdur. Kapsam ve kabul sınırları ayrıca belgelenmiştir.
- **Menü Çubuğu Düzenleyici:** Uygulamalar gizli bir grupta toplanabilir ve bir ok düğmesiyle gizlenip gösterilebilir. Aranabilir bir liste ve bir simgeyi açma içerir. macOS 27’nin özel görünürlük arayüzü çalışma anında denetlenir; sistem panelleriyle uyumluluk sınırı araçta açıklanır.
- **Güncelleme merkezi:** Homebrew dışındaki uygulamalar için Sparkle, isteğe bağlı App Store ve uygulamaya bağlı herkese açık GitHub sürüm kaynaklarıyla bağımsız bir güncelleme merkezi. Denetimler elle başlatılır; kurulum yayıncının kendi akışında sürer.
- **İnternet Kontrolü (deneysel):** İmzalı uygulama kimliğine göre izin/engelleme kuralları, bir bağlantı listesi ve bir Network Extension. Süzgeç açılışta kapalıdır; kullanmak macOS uzantı/ağ süzgeci onayı gerektirir. Kurallar yeni bağlantılara uygulanır; gerçek engellemenin kabulü henüz tamamlanmadı. Kapsam ve doğrulama ayrıca belgelenmiştir.

### Changed
- **Dağıtım:** Depo özel olduğundan indirmek GitHub erişimi gerektiriyor. Anonim Sparkle güncelleme adresine ulaşılamadığından bu sürüm Sürüm sayfasından indirilip elle kurulmalı.

## 0.1.5 — November 6, 2026

### Features
- **DMG yükleyici:** Yükleyici penceresinde MacPocket’in kendi simgesi, Uygulamalar klasörüne sürükle-bırak kurulum, Retina arka planı ve Türkçe/İngilizce yönergeler var. Otomatik güncellemeler için mevcut ZIP ve Sparkle akışı korunur.
- **SSH Yöneticisi:** SSH config düzenleme, bağlantı ve ProxyJump testleri, Terminal/iTerm2/Ghostty ile bağlanma, anahtar ve known_hosts yönetimi, yedekler ve genel bir kısayolla hızlı bağlanma için tek bir çalışma alanı. Türkçe/İngilizce arayüz ve mevcut SSH yöneticilerinden tercih/yedek içe aktarma eklendi.
- **AI kullanım takibi:** Claude, Codex/ChatGPT ve Grok hesaplarının kotaları menü çubuğundan, kullanım ekranından ve küçük yüzen bir panelden ayrı ayrı izlenebilir. Claude için ayrı profiller, profil klasörü keşfi, açık bir kullanıcı eylemiyle oturum açma, hesap yönetimi, kota uyarıları ve hesap başına yenileme bekleme süresi politikası var.
- **Komut Çubuğu, Dosya Rafı ve Dock Önizlemeleri:** Araçlara ve içeriğe hızlı erişim, dosya/metin/görüntü toplama ve aktarma, Dock’tan pencere önizlemeleri.
- **Ekran görüntüsü ve fare araçları:** Kaydırmalı ekran görüntüleri, ekrana sabitlenen yakalamalar ve uygulama başına fare tuşu atamaları.

### Improved
- **Modüller:** Modülleri tek tek açıp kapatma ve kapalı modüllerin kaynaklarını serbest bırakma iyileştirildi.
- **Ses ve güncellemeler:** Uygulama başına ses yönlendirme, kanal tabanlı güncelleme kaynakları ve koşullu uyanık tutma iyileştirildi.
- **Araçlar:** Sekmelerdeki kart hizalaması düzenlendi.
- **Alt+Tab:** Panel uygulama odağını almadan açılır. Hızlı seçim, gecikmeli panel gösterimi ve Alt bırakıldığında seçili pencereye geçiş iyileştirildi.

### Removed
- **Araçlar:** Kenar çubuğunda ya da sistem ayarlarında bulunan işlevler için yinelenen araç kartları kaldırıldı.

### Security
- **DMG yükleyici:** DMG indirmesi Apple tarafından imzalanır ve onaylanır (notarize).
- **İzinler:** Her iznin hangi özellikler tarafından kullanıldığını gösterme iyileştirildi.

## 0.1.4 — November 5, 2026

### Features
- **Harf Biçimleri:** 14 metin/kod biçimi, Türkçe/İngilizce İ/ı kuralları, 300 ms gecikmeli canlı önizleme, satır satır toplu dönüştürme, kısaltma/sayı bölme ve Latin harf sadeleştirme. Tüm biçimler karşılaştırılabilir, tek tek ya da toplu kopyalanabilir; seçili sonuç girdi olarak kullanılabilir. Metin istatistikleri gösterilir. İşlem yereldir, 64 KiB girdi sınırı vardır; iptal edilen ya da eskiyen sonuçlara karşı koruma vardır.
- **Pratik Araçlar:** Sol menüde ayrı, çevrimdışı bir çalışma alanı: JSON düzenleme/küçültme, standart/URL güvenli Base64, URL parametre kodlama, JWT içerik ve zaman incelemesi, SHA-256/SHA-512, toplu UUID v4, güvenli parola/belirteç, Unix saniye/milisaniye dönüştürme, satır farkı ve metin/Wi-Fi QR üretimi.
- **Pratik Araçlar:** Arama, kalıcı sık kullanılanlar, örnekler, geçici araç taslakları, hata/ilerleme durumları, kopyalama ve metin/PNG dışa aktarma içerir. JSON büyük sayıları ve anahtar sırasını korur; JWT imzaları doğrulanmaz.
- **Hava Durumu:** Menü çubuğu sıcaklığı ve bir durum simgesini gösterir; hissedilen sıcaklık seçeneği ile saatlik ve beş günlük tahmin panelleri vardır. Bir il/ilçe arayıp konumunu seçebilirsin; seçim uygulama yeniden açıldığında korunur. Konum panelden ya da Menü Çubuğu ayarlarından değiştirilebilir.
- **Hava Durumu:** Saatlik otomatik yenileme ve bağlantı hatalarında son başarılı veriyi tutma içerir.
- **USB Çıkarma Yöneticisi:** Harici fiziksel diskleri ve bölümlerini listeler; güvenli tekli/toplu çıkarma, diski kullanan süreçler ve açık dosyalar, Finder’a ve uygulamaya geçiş sunar. Dahili/başlangıç diskleri korunur; yeniden takılan bir disk eski seçimi devralmaz.
- **Yerel Ağ:** Aygıtları ad, üretici (yerleşik MACLookup ve IEEE kayıtları), tür, IP/MAC ve gecikmeye göre listeler. Birden çok ağ birlikte taranabilir (Wi-Fi, Ethernet, elle eklenen VLAN aralıkları). Ayrıntı paneli ağ haritası, canlı ping, port taraması, risk uyarıları, Wake-on-LAN ve yeni aygıt bildirimi sunar.
- **Yerel Ağ:** Normal bir ağ taraması, kurulu yardımcı servis aracılığıyla seçili tüm alt ağlarda MAC aramasını ayrı bir düğme ya da tarama başına parola olmadan kendiliğinden tamamlar. Doğrudan arama aynı anda 32 ping ile sınırlıdır ve normal taramada görünmeyen aygıtları da ekler.
- **Güç Zamanlaması:** Yinelenen uyanma/açılma ve uyku/kapanma saatleri ile tek seferlik olaylar.

### Improved
- **Araç arayüzleri:** 57 katalog girdisi için ekranların ve yönlendirmenin envanteri çıkarıldı. Dar bir pencerede başlık eylemleri alt satıra geçer; kısa ayar ekranları kaydırılabilir.
- **Araç arayüzleri:** USB/Thunderbolt, disk sağlığı, Bluetooth, ağ trafiği ve başlangıç öğelerinde yükleniyor, yenileniyor, boş ve hata durumları ayrıldı. Ekran kaydı hazırlanıyor/kaydediliyor aşamalarını gösterir; dosya tamamlandığında başarı bildirilir.
- **Araç performansı:** Ağ Trafiği gruplarının toplamları tek geçişte hesaplanır. Sıfırla artık fazladan bir `nettop` başlatmıyor; bekleyen eski sonuçlar yeni oturuma sızmaz.
- **Araç performansı:** Harici disk yokken USB çıkarma listesi üç yerine tek bir `diskutil` sorgusu yapar. Hava Durumu, dakikada bir denetim döngüsü yerine doğrudan saatlik yenileme zamanını bekler; konum seçili değilse zamanlayıcı başlamaz.
- **Yerel Ağ:** Diğer alt ağlardaki MAC bilgisi SNMP hedef IP–arayüz eşleştirmesini kullanır; eşleştirilemeyen arayüz MAC’leri için bir açıklama, doğrudan ARP sonuçlarına ve arayüz/adres süzgecine öncelik verilir.

### Fixed
- **Araç arayüzleri:** Arama odağı ve ağ haritasına klavyeyle erişim düzeltildi. Ses çıkışı hataları artık görünüyor.
- **Yerel Ağ:** MAC araması sırasında kaldırılmış bir ağ için sonuç yazılmaz. Geçici yol yalnızca başarıyla eklendiyse temizlenir; yalnızca Bonjour ile bulunan aygıtlar da listelenir.
- **Yerel Ağ:** Sihirbazdaki yardımcının servis kimliği, dosya yolu ve XPC adı korunur; normal bir tarama yeniden kurulum/onay tetiklemez.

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
