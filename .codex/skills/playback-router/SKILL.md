# Skill: playback-router

## Amac
Server (Windows tabanli remote playback) ve VLC (cihaz ici playback) rotalari arasinda kullaniciya net, tutarli ve teknik olarak dogru bir deneyim sunmak.

## Ne Zaman Kullanilir
- Route secimi, route degisimi veya route metinleri duzenlenirken
- Server session/seek/buffering olaylari ele alinirken
- VLC ve server davranis farklari kullaniciya anlatilirken

## Route Politikasi
1. Her zaman iki secenek gorunur olmali: `Server` ve `VLC`.
2. Kullanici secimi acik ve geri alinabilir olmali.
3. VLC seceneginde DV/HDR renk sapmasi riski acikca belirtilmeli.
4. Server seceneginde ev ici ag gereksinimi (host/port) ve olasi baglanti hatalari net olmali.

## Durum Dili Standardi
- Durumlar kisa, eylem odakli ve anlasilir olmali:
  - Baglaniyor
  - Session baslatiliyor
  - Buffering
  - Hazir
  - Hata (aksiyon onerisi ile)
- Hata metninde en az bir uygulanabilir adim olmali (or. host/port kontrol et).

## Teknik Kontrol Noktalari
1. Ilk kare watchdog davranisini bozma.
2. Seek commit/pending durumlari ile HUD etiketi tutarli olsun.
3. Dynamic range bilgisi (SDR/HDR/DV) kullaniciya yanlis guven vermeyecek bicimde gosterilsin.
4. Server tarafinda hata oldugunda sessizce basarisiz olma; kullaniciya don.

## Uygulama Rehberi (Bu Repo Icin)
- `Sources/SourceSelectionView.swift`
- `Sources/ServerPlayerViewHost.swift`
- `Sources/RemotePlaybackManager.swift`
- `Sources/ContentView.swift` (oynatim HUD etkileri)

## Cikti Beklentisi
- Degisiklik aciklamasinda su net olmali:
  - Secilen rota ve neden
  - Kullaniciya gosterilen durum/hata dili
  - VLC DV/HDR risk metni kontrolu

