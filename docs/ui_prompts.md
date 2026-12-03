# Промты для рисования HUD/UI Horde TD — пиксель-арт, космос-киберпанк

Стиль-микс: **Valheim** (атмосферный свет/туман/настроение) × **Minecraft** (блочная воксельная читаемость) × **Brotato** (жирные аркадные пиксель-спрайты и UI). Общий стиль: **космос-киберпанк** — неон над мёртвыми мирами, CRT-сканлайны, пиксель-шрифты.

Палитра (~32 цвета, nearest-neighbor): космос `#0B0E14`, панели `#131A24`, неон-циан `#35E0FF`, неон-маджента `#FF3D81`, янтарь `#FFB347`; игрок всегда неоново-зелёный `#4DFF88`; Стальной Рой `#9FB4C8`; Пепельный Завет `#C86BFF`; Грозовые Кланы `#FFC857`; нейтралы/мёртвые миры `#4A5568`; текст `#D8E6F2`.

Лор: `docs/lore.md` — галактика насыщена жизнью; внутренняя конкуренция рас выжгла миры; уцелевшие обитаемые планеты заняты; 4 расы на волоске борются за гексы поверхности за право существовать.

---

## Промт 1 — экран материка (hex overworld, орбитальная карта)

```
Pixel art game UI mockup, 16:9, 1600x900, chunky 32-bit pixels with dithering, space-cyberpunk grand strategy screen: orbital hex-map of a contested planet surface, deep space black #0B0E14 with starfield and dithered nebula, hex cells neon-outlined by faction: player neon green #4DFF88, steel #9FB4C8, violet #C86BFF, amber #FFC857, dead neutral gray #4A5568; ruined worlds as cracked gray hexes with ash dither; fortress markers as tiny pixel anchor-towers, active battles as blinking magenta pixels, tiny white pixel garrison numbers; unscouted hexes covered by scanline static fog; selected hex outlined 2px white.
Right 30%: cyberpunk terminal side panel, dark #131A24 with 2px neon cyan #35E0FF borders and pixel corner brackets, pixel font labels: hex info card (faction banner, garrison list with unit pixel icons, resource icons), nine unit-type rows each with name + four chunky pixel stepper buttons (-10 -1 +1 +10) + count, wide neon magenta ATTACK MODE button, VIEW BATTLE and ENTER HEX buttons, diplomacy row (ALLIANCE / PEACE / WAR) as pixel seal chips, scout button with pixel spyglass, transfer button with pixel drop-pod cart, faction legend with colored pixel shields, event log as green terminal monospace text.
Top bar: pixel planet glyph, cycle counter, player faction shield, credit and ore counters with pixel icons.
Style mix: Valheim atmospheric fog and mood light, Minecraft blocky voxel readability, Brotato bold chunky arcade UI; subtle CRT scanlines, 1px highlight bevels on buttons, limited 32-color palette, nearest-neighbor crisp pixels, no smooth vectors.
```

Negative: `smooth vector, painterly, photorealistic, 3d render, anti-aliased curves, modern flat material design, rounded mobile UI, blurry, gibberish text, watermark, neon overload`

---

## Промт 2 — экран боя клетки (пиксель-диорама TD)

```
Pixel art game UI mockup, 16:9, 1600x900, tower-defense battle screen over an angled voxel diorama rendered in chunky pixel art: Minecraft-blocky green terrain with dirt path pixels, blue water pixels with sand ford, blocky trees and gray rocks, Valheim-style fog and warm neon dusk lighting, pixel fortress with neon-red roofs at center, small outpost keeps at glowing resource crystals, hundreds of tiny 8-12px Brotato-style soldier sprites in formation lines (neon green player infantry front, archers behind), enemy magenta-gray horde streaming from two map gates, pixel arrow and cannon towers with 1px tracer lines, death puffs as 4-frame pixel particles.
HUD overlay: top-left stacked terminal plates (#131A24, 2px cyan border, pixel font): structures captured 0/3, target HP, garrison, attackers, reserve; army info line with formation name; battle status line "X attacks Y - your defense" in magenta.
Bottom-left: build & hire terminal panel: structure selector arrows, building rows with level pips and pixel progress bars, row of 13 chunky building buttons with pixel icons (barracks, range, stable, walls, watchtower, market, forge, spear hall, knight order, assembly, den, altar, siege yard), upgrade / repair / retreat buttons (retreat = pixel white flag), 4x3 hire grid of unit buttons with cost tags.
Bottom-right: five formation toggle buttons (LINE / WEDGE / SQUARE / CIRCLE / COLUMN) with 8px formation diagrams, split-army button.
Bottom-center: wide TO WORLD MAP button with pixel planet icon.
Placement ghost: translucent green pixel tower box + thin neon range ring on terrain.
Style: chunky 32-bit pixels, dithering, limited palette, CRT scanlines subtle, 1px bevels, crisp nearest-neighbor, no smooth vectors, no photorealism.
```

Negative: `smooth vector, painterly, photorealistic, 3d render, anti-aliased, sci-fi holographic blue glass, modern flat UI, blurry, gibberish text, watermark, cluttered overlap`

---

## Промт 3 — лист пиксель-иконок

```
Pixel art icon sheet, 4x4 grid of 32x32 icons upscaled nearest-neighbor to 128x128, space-cyberpunk medieval-scavenger theme, limited palette neon cyan #35E0FF / magenta #FF3D81 / amber #FFB347 / green #4DFF88 on #131A24, 1px black outline + 1px top highlight, Brotato-like chunky readable silhouettes at 16px:
row 1 units: infantry sword+shield, archer bow, cavalry horse head, spearman spear wall, knight great helm, golem stone fist, berserk twin axes, necromancer skull staff;
row 2: catapult siege engine, credit coin stack, iron ore chunk, scrap metal bundle, bone trophy, ash urn, alloy ingot, composite plate, chitin shard, obsidian shard;
row 3 buildings: barracks banner, range target, stable horseshoe, walls crenellation, watchtower eye, market scales, forge anvil, spear hall spear rack, knight order cross shield, assembly gear, den claw, altar flame, siege yard catapult;
row 4 diplomacy & actions: alliance joined shields, peace dove scroll, war crossed swords, scout spyglass, transfer drop-pod, retreat white flag, repair hammer, upgrade chevron, sell coin-back, formation line diagram, formation wedge diagram, formation circle diagram.
Style: crisp pixel art, dithered shading, consistent light from top-left, no text, no anti-aliasing.
```

Negative: `text, letters, watermark, photo, 3d render, smooth gradients, anti-aliased edges, inconsistent lighting, blurry`

---

## Промт 4 — титул + баннеры победы/поражения

```
Pixel art title screen, space-cyberpunk: blocky voxel planet in deep space with neon hex-grid overlay and four faction banners (green, steel, violet, amber) planted on continents, dithered starfield and nebula, dead gray cracked worlds in background, chunky pixel-font title "HORDE TD" in neon cyan with magenta glow, subtitle "the right to exist", two chunky pixel buttons NEW CAMPAIGN / CONTINUE with 2px borders and 1px bevel, bottom credit line in tiny pixel font; alternate banner variants: VICTORY (neon green laurel pixels + captured anchor-tower silhouette) and DEFEAT (broken white pixel flag on ruined keep, magenta static), CRT scanlines subtle, 16:9, limited 32-color palette.
```

Negative: `smooth vector, painterly, photorealistic space photo, 3d render, anti-aliased, illegible text, watermark, neon overload`

---

## Параметры генерации и перенос в Godot

- Aspect 16:9, 1600×900; проверка читаемости на 1280×720.
- SDXL: pixel-art LoRA / триггер «pixel art», steps 30–40, CFG 6–8, DPM++ 2M Karras; апскейл только nearest-neighbor.
- Midjourney: `--ar 16:9 --style raw --v 6` + «pixel art, 32-bit, dithering»; иконки `--ar 1:1`.
- Пиксель-шрифты: m5x7 / Press Start 2P / Fusion Pixel (кириллица!).
- Godot: texture filter = nearest, pixel snap в viewport, Theme: StyleBoxFlat панели #131A24 + 2px бордеры #35E0FF, кнопки с 1px bevel, неон-акценты маджента/янтарь; CRT-сканлайны — лёгкий shader overlay (опционально).
- После генерации: нарезать иконки (32×32), собрать Theme, заменить серые кнопки; сохранить палитру в `docs/palette.png`.
