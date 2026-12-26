# Çentik

MacBook çentiğini dinamik adaya çeviren küçük bir macOS uygulaması. Swift ve SwiftUI ile yazıldı, dış bağımlılığı yok.

![Kapalıyken](docs/kapali.png)
![Müzik](docs/muzik.png)
![Bugün](docs/bugun.png)
![Araçlar](docs/araclar.png)
![Kim ne yiyor](docs/uygulamalar.png)

Görüntülerdeki veriler örnektir.

## Özellikler

- **Kapalıyken:** saat, tarih, pil, çalan şarkının kapağı. Ses, parlaklık, şarj, kulaklık, indirme ve biten uzun işler için kısa göstergeler.
- **Müzik:** Spotify ve Apple Music kontrolü, kapak, ilerleme çubuğu.
- **Bugün:** bulunduğun şehrin hava durumu, günün planı, toplantıya katılma düğmesi, zamanlayıcı.
- **Dosya rafı:** sürükle bırak, AirDrop.
- **Notlar ve pano:** hızlı not, son 20 kopya (yalnızca bellekte).
- **Araçlar:** uyanık tut, karanlık mod, ekran alıntısı, ekrandan metin alma, renk seçici, mikrofon, kilit, Kestirmeler, yüzü ortalayan ayna.
- **Sistem:** işlemci, GPU, bellek, sıcaklık, enerji, disk, ağ. Kutuya tıklayınca hangi uygulamanın ne kadar kullandığı.
- **Cihaz pilleri:** bağlı Bluetooth cihazları, Galaxy Buds için sol, sağ ve kutu ayrı.
- **İnternet sayacı:** başlat, duraklat, sıfırla.
- **Pil:** şarj sınırı, bir seferlik %100 doldurma, düşük güç modu.
- **Claude Code oturumları:** yerel kayıtlardan durum ve token sayısı.

## Kurulum

Çentikli, Apple Silicon bir MacBook ve Apple komut satırı araçları gerekir. Xcode'a gerek yok. macOS 27.4 üzerinde denendi.

```bash
xcode-select --install   # araçlar kurulu değilse
bash kur.sh
```

Betik derler, testleri çalıştırır, `Centik.app` oluşturup açar.

Gerçek pencere ve servislerle canlı test:

```bash
./Centik.app/Contents/MacOS/Centik --canli testler
```

Canlı test sesi ve şarj sınırını bir an değiştirip geri alır, 5 MB indirme yapar.

## İzinler

Konum, takvim, kamera, Bluetooth, otomasyon (Spotify, Music, System Events) ve ekran kaydı izinleri ilgili özellik kullanılınca istenir. Uygulama geliştirici sertifikasıyla imzalı olmadığı için macOS her derlemeden sonra izinleri yeniden sorabilir.

## Gizlilik

Pano, notlar, kamera görüntüsü ve Claude kayıtları Mac'ten çıkmaz. İnternete yalnızca hava durumu (Open-Meteo) ve şarkı kapağı (Spotify) için bağlanır. Hava durumu için konum yaklaşık 1 km'ye yuvarlanarak gönderilir, şehir adını Apple'ın servisi bulur. İzin verilmezse son bilinen yer, o da yoksa İstanbul kullanılır.

## Bilinen sınırlar

- Şarj sınırı, parlaklık ve sıcaklık Apple'ın belgelenmemiş arayüzlerini kullanır, bir macOS güncellemesinde bozulabilir.
- Düşük güç modu her seferinde yönetici onayı ister.
- Galaxy Buds desteği yalnızca Buds3 Pro ile denendi.

## Teşekkür

- Hava durumu verisi: [Open-Meteo](https://open-meteo.com) (CC BY 4.0)
- Galaxy Buds mesaj biçimi: [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient) protokol notları
