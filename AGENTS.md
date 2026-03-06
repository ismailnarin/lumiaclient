# AppleTVTorrent AGENTS

Bu dosya yalnizca `AppleTVTorrent` projesi icin gecerlidir.
Global Codex davranisini degistirmez.

## Proje Kimligi ve Sinirlar
- Bu repo, Apple TV (tvOS) icin Stremio + Plex benzeri kisisel bir hobi projesidir.
- Hedef kullanim tek kullanici, ev ici ag ve kisisel medya tuketimidir.
- Enterprise, multi-tenant, DRM veya ticari operasyon varsayilmaz.

## Zorunlu Gelistirme Prensipleri
- `tvOS-first` zorunludur: cozumler once tvOS UX ve input modeline gore tasarlanir.
- iOS touch-first desenleri varsayilan olarak kullanilmaz.
- Kurallar zorunludur; istisna sadece teknik gerekce acikca belirtilirse kabul edilir.

### Focus Continuity
- Her yeni ekranda deterministik bir ilk focus hedefi olmali.
- Modal/overlay kapanisinda focus, mantikli onceki hedefe geri donmeli.
- Bos liste/hata ekranlarinda focusable bir kacis veya kurtarma aksiyonu olmali.
- Overlay/drawer/modal acikken alttaki katman focus veya remote komut alamamali (input capture zorunlu).

### Siri Remote Uyumlulugu
- `onMoveCommand`, `onPlayPauseCommand`, `onExitCommand` davranislari net tanimli olmali.
- Komutlar modal acik/kapali durumlara gore tutarli calismali.
- tvOS'ta modal/panel kapatma icin varsayilan yol geri (`onExitCommand`) olmali; gereksiz "Kapat" butonlari eklenmemeli.

### Gorsel Dil ve Etkilesim
- `tvGlassCard` ve `tvParallaxMotion` dili ile tutarli bilesen kullan.
- Ani ve sert gecislerden kacin; tvOS uyumlu yumusak animasyon kullan.

### Playback Route Netligi
- Kullaniciya iki rota her zaman acik olmali: `Server` ve `VLC`.
- Secim gorunur ve geri dondurulebilir olmali.
- VLC rotasinda DV/HDR renk sapmasi riski her zaman acik metinle belirtilmeli.

### Ev Ici Ag Varsayimi
- Server baglanti hatalari aksiyonlu geri bildirimle donmeli (host/port, erisilebilirlik).

## Kod Alani Sahipligi (Dosya Odakli)
- Kaynak secimi/filtre/siralama: `Sources/SourceSelectionView.swift`
- Yerel torrent stream lifecycle: `Sources/StreamingViewModel.swift`
- Remote session/state: `Sources/RemotePlaybackManager.swift`, `Sources/ServerPlayerViewHost.swift`
- Player/HUD/focus/remote komutlari: `Sources/ContentView.swift`, `Sources/CardButtonStyle.swift`
- Bu dosyalarda degisiklik yaparken tvOS-first checklist uygulanmasi zorunludur.

## Definition of Done (Her Feature/Fix)
1. Focus path dogrulamasi yapildi.
2. Siri Remote komut davranisi dogrulandi.
3. Server ve VLC icin temel smoke test yapildi.
4. Hata/bos durumlarda kullanici yonlendirmesi saglandi.
5. VLC senaryosunda DV/HDR davranisi kullaniciya acik bildirildi.

## Proje-Ozel Skills
Bu repoda asagidaki skills kullanilir:

- `tvos-ui-focus`
  - Aciklama: tvOS arayuz, focus, motion ve uzaktan kumanda etkilesimi standartlari.
  - Dosya: `.codex/skills/tvos-ui-focus/SKILL.md`
- `playback-router`
  - Aciklama: Server vs VLC playback karari, durum dili ve hata akislari.
  - Dosya: `.codex/skills/playback-router/SKILL.md`
- `source-intelligence`
  - Aciklama: Torrent kaynak filtreleme/siralama/kalite karar modeli.
  - Dosya: `.codex/skills/source-intelligence/SKILL.md`

### Skill Tetikleme Kurali
- Kullanici skill adini acikca yazarsa ilgili skill zorunlu kullanilir.
- Gorev tanimi bir skill aciklamasiyla bariz eslesiyorsa ilgili skill zorunlu kullanilir.
- Birden fazla skill gerekirse en az sayida skill birlikte uygulanir.
- Bu kurallar sadece `AppleTVTorrent` altinda aktiftir.
