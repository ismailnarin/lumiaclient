# Skill: tvos-ui-focus

## Amac
AppleTVTorrent icinde tvOS arayuz, focus, motion ve Siri Remote etkilesimini tutarli ve kaliteli tutmak.

## Ne Zaman Kullanilir
- Focus kaybi, focus sekmesi, modal kapaninca odak kaymasi gibi hatalarda
- HUD, overlay, modal veya kart bazli ekranda tvOS davranisi tasarlanirken
- Parallax, scale, highlight veya remote gesture davranisi iyilestirilirken

## Zorunlu Checklist
1. Her ekran icin bir ilk focus hedefi tanimla.
2. Modal/overlay ac-kapa dongusunde focus geri donusunu test et.
3. `onMoveCommand`, `onPlayPauseCommand`, `onExitCommand` davranislarini durum bazli dogrula.
4. Bos/hata durumlarinda en az bir focusable kurtarma aksiyonu birak.
5. Focus degisimi animasyonlarini kisa, yumusak ve tvOS uyumlu tut.
6. Overlay/drawer acikken alttaki layer'in focus ve remote input almadigini dogrula.

## Uygulama Rehberi (Bu Repo Icin)
- Tasarim dili:
  - `tvGlassCard` ve `tvParallaxMotion` ile tutarli kal.
  - Mevcut tokenlara sadik kal (`PlayerDesignTokens`).
- Focus ve komut merkezleri:
  - `Sources/SourceSelectionView.swift`
  - `Sources/ContentView.swift`
  - `Sources/CardButtonStyle.swift`

## Anti-Pattern Kara Listesi
- Dokunmatik odakli iOS kaliplari dogrudan tasimak
- Focus hedefi olmayan yeni ekran eklemek
- Modal kapaninca odagi rastgele birakmak
- Sert ve ani animasyonlar
- Remote komutlarini tek bir duruma sabitlemek
- tvOS panel/modal kapanisini butonlarla zorlamak (geri/exit akisi yerine)

## Cikti Beklentisi
- Yapilan degisiklik notunda su uc baslik gecmeli:
  - "Focus giris noktasi"
  - "Focus geri donus yolu"
  - "Remote komut davranisi"
