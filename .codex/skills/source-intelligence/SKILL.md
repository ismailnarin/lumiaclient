# Skill: source-intelligence

## Amac
Torrent kaynak listesinde kalite, oynatilabilirlik ve kullanici tercihini tvOS akisina uygun sekilde optimize etmek.

## Ne Zaman Kullanilir
- Kaynak filtreleme/siralama mantigi guncellenirken
- Kaynak karti bilgi yogunlugu degistirilirken
- "Uygun kaynak yok" veya dusuk guvenli kaynak senaryolari ele alinirken

## Siralama ve Filtreleme Ilkeleri
1. Hizli erisim: remote ile kolay gezilen filtre cubugu.
2. Oncelik sinyalleri:
  - Cozunurluk (4K/1080p)
  - HDR tipi (HDR/DV)
  - Dil onceligi (TR/EN)
  - Seed/peer ve dosya butunlugu
3. "Recommended" siralama yalnizca tek metrik degil, birlesik kalite sinyali ile olmali.

## Kart Bilgi Standardi
- Her kaynak kartinda net ve kisa sekilde:
  - Kalite/cozunurluk
  - HDR tipi
  - Boyut
  - Seed/peer
  - Gerekliyse codec veya oynatim riski notu

## Fallback Kurallari
1. Filtre sonucu bossa, kullaniciyi kilitleme; sifirlama aksiyonu sun.
2. Dusuk guvenli kaynaklarda kullaniciya risk bilgisi ver.
3. Secili kaynak kaybolursa focus ve secim mantikli bir adaya donmeli.

## Uygulama Rehberi (Bu Repo Icin)
- `Sources/SourceSelectionView.swift`
- `Sources/Models.swift`
- `Sources/TorrentioService.swift`
- `Sources/MediaDetailView.swift` ve `Sources/EpisodeSelectionView.swift` (baglamsal secim)

## Cikti Beklentisi
- Degisiklik notunda su uc madde yer alsin:
  - Filtre/siralama davranisi
  - Bos/fallback davranisi
  - Kart ustunde gosterilen kritik metadata

