# Aim source table (#129 M1)

What the aim rows of `tweaks/game_mw4` and `tweaks/game_mw3` rest on. Every page below
was fetched whole on 2026-12-02 and its settings list read; none is a search snippet.
A value is in "Values" only with two pages from two different sites; everything else is
in "Held" with its reason and gets no row. `runtime/tests/rows/game_mw4.Tests.ps1` fails
a "Values" line with fewer than two sites.

How to read it:

- "Kind" says whether the pages give the value as the game's default, as their
  recommendation, or both.
- "Key" is the local config key as the old tree recorded it. No game was installed where
  this table was written, so no key here was read in an installed file.
- The publisher's own pages give almost no values: the MW3 controls guide says only
  "keep your ADS Sensitivity Multiplier at 1.00 or lower", and the MW4 PC article names
  no aim setting. The rest are editorial guides.
- Three sites (cloudspress.com, androidexperto.com, positioniseverything.net) carry the
  same article; it counts as one page and is cited once.
- Three pages could not be fetched (overgear.com, dving.net, dotesports.com) and are not
  cited.
- CS2 is not here: the new tree has no CS2 rows and the game is on no test machine.

## Values

| Game | Setting | Value | Kind | Key | Row | Pages |
|---|---|---|---|---|---|---|
| MW4 | ADS Sensitivity Transition Timing | Instant | recommended; the default is Gradual | `ADSTimingSensitivity@1` (`immediately`) | `game_mw4:ads_timing_sensitivity` | https://www.dexerto.com/wikis/modern-warfare-4/mouse-keyboard-settings/ https://allthings.how/modern-warfare-4-mouse-sensitivity-and-ads-multiplier-settings-pc-defaults/ https://tech.yahoo.com/gaming/articles/best-settings-modern-warfare-4-150836634.html |
| MW4 | ADS Sensitivity Multiplier | 1.00 | default and recommended; one page recommends 0.90 (dexerto.com) | `ADSSensitivity@1` | no row (preference, owner 2026-12-03) | https://allthings.how/modern-warfare-4-mouse-sensitivity-and-ads-multiplier-settings-pc-defaults/ https://playhub.com/blog/call-of-duty/modern-warfare-4-best-settings-125625 https://www.cloudspress.com/modern-warfare-4-settings-the-best-controller-and-mouse-and-keyboard-setup/ |
| MW4 | Focus Behavior | Hold | recommended; one page lists Toggle (futives.com) | none (binary profile, D-16) | `game_mw4:focus_behavior` (manual) | https://www.dexerto.com/wikis/modern-warfare-4/mouse-keyboard-settings/ https://tech.yahoo.com/gaming/articles/best-settings-modern-warfare-4-150836634.html |
| MW4 | Change Zoom Activation | Melee | recommended | none (binary profile, D-16) | `game_mw4:change_zoom_activation` (manual) | https://www.dexerto.com/wikis/modern-warfare-4/mouse-keyboard-settings/ https://futives.com/games/mw4 |
| MW4 | Change Zoom Activation | Sprint/Tactical Sprint/Focus | recommended, on controller pages | none (binary profile, D-16) | `game_mw4:change_zoom_activation` (manual) | https://www.dexerto.com/wikis/modern-warfare-4/best-controller-settings/ https://tech.yahoo.com/gaming/articles/best-settings-modern-warfare-4-150836634.html |
| MW4 | World Motion Blur | Off | default and recommended | `MotionBlur@0` | `game_mw4:motion_blur` | https://www.dexerto.com/wikis/modern-warfare-4/best-pc-settings/ https://allthings.how/best-modern-warfare-4-pc-graphics-settings-every-option-explained/ https://playhub.com/blog/call-of-duty/modern-warfare-4-best-settings-125625 |
| MW4 | Weapon Motion Blur | Off | default and recommended | `WeaponMotionBlur@0` | `game_mw4:weapon_motion_blur` | https://www.dexerto.com/wikis/modern-warfare-4/best-pc-settings/ https://allthings.how/best-modern-warfare-4-pc-graphics-settings-every-option-explained/ https://playhub.com/blog/call-of-duty/modern-warfare-4-best-settings-125625 |
| MW4 | ADS Field of View | Affected | default and recommended | `ADSFovScaling@0` (which boolean reads Affected is unconfirmed) | none: pending-owner | https://www.dexerto.com/wikis/modern-warfare-4/best-pc-settings/ https://allthings.how/best-modern-warfare-4-pc-graphics-settings-every-option-explained/ https://tech.yahoo.com/gaming/articles/best-settings-modern-warfare-4-150836634.html |
| MW4 | Custom Sensitivity Per Zoom | Off | default and recommended | none on record | none: the switch has no key on record | https://www.dexerto.com/wikis/modern-warfare-4/mouse-keyboard-settings/ https://allthings.how/modern-warfare-4-mouse-sensitivity-and-ads-multiplier-settings-pc-defaults/ https://playhub.com/blog/call-of-duty/modern-warfare-4-best-settings-125625 |
| MW3 | ADS Sensitivity Multiplier | 1.00 | recommended; the publisher says 1.00 or lower | `ADSSensitivity@0` | no row (preference, owner 2026-12-03) | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 https://www.gfinityesports.com/guides/modern-warfare-3-best-mouse-keyboard-settings https://www.callofduty.com/guides/training/call-of-duty-modern-warfare-III-play-guides-training-controls-pc |
| MW3 | ADS Sensitivity Multiplier (Focus) | 1.00 | recommended | `ADSHoldBreathSensitivity@0` | no row (preference, owner 2026-12-03) | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 https://www.gfinityesports.com/guides/modern-warfare-3-best-mouse-keyboard-settings |
| MW3 | Monitor Distance Coefficient | 1.33 | recommended | `MouseMonitorDistanceCoeff@0` (the file's exact number is unconfirmed) | none: pending-owner | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 https://www.gfinityesports.com/guides/modern-warfare-3-best-mouse-keyboard-settings |
| MW3 | Custom Sensitivity Per Zoom | Off | recommended | none on record | none: the switch has no key on record | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 https://www.gfinityesports.com/guides/modern-warfare-3-best-mouse-keyboard-settings |
| MW3 | World Motion Blur | Off | recommended | none on record | none: no key on record | https://dexerto.com/call-of-duty/modern-warfare-3-best-settings-on-pc-for-fps-graphics-visibility-more-2336306 https://www.oneesports.gg/call-of-duty/mw3-best-settings-pc-guide-graphics/ |
| MW3 | Weapon Motion Blur | Off | recommended | `WeaponMotionBlur` | `game_mw3:weapon_motion_blur` | https://dexerto.com/call-of-duty/modern-warfare-3-best-settings-on-pc-for-fps-graphics-visibility-more-2336306 https://www.oneesports.gg/call-of-duty/mw3-best-settings-pc-guide-graphics/ |
| MW3 | ADS Field of View | Affected | recommended | `ADSFovScaling@0` (which boolean reads Affected is unconfirmed) | none: dropped in the port map | https://dexerto.com/call-of-duty/modern-warfare-3-best-settings-on-pc-for-fps-graphics-visibility-more-2336306 https://www.oneesports.gg/call-of-duty/mw3-best-settings-pc-guide-graphics/ |

## Held

No row ships for these. A line moves up only with two pages from two sites.

| Game | Setting | Why it is held | Pages read |
|---|---|---|---|
| MW4 | ADS Sensitivity Multiplier (Focus) | No page gives the mouse value. The controller pages split: 1.00 as the default and on one settings list, 0.90 on another. | https://allthings.how/modern-warfare-4-default-pc-keybinds-and-controller-settings-plus-how-to-rebind/ https://futives.com/games/mw4 https://tech.yahoo.com/gaming/articles/best-settings-modern-warfare-4-150836634.html |
| MW4 | Monitor Distance Coefficient | The pages split: 1.33 is the default, two guides recommend 1.78 for a 16:9 screen. | https://allthings.how/modern-warfare-4-mouse-sensitivity-and-ads-multiplier-settings-pc-defaults/ https://www.dexerto.com/wikis/modern-warfare-4/mouse-keyboard-settings/ https://www.cloudspress.com/modern-warfare-4-settings-the-best-controller-and-mouse-and-keyboard-setup/ |
| MW4 | Per-zoom multipliers, tactical stance multiplier | On no page read. | none |
| MW4 | Field of View | A preference (#129): the pages give 95 as the default and 105, 110 and "90 to 120" as advice. | https://allthings.how/best-modern-warfare-4-pc-graphics-settings-every-option-explained/ https://www.dexerto.com/wikis/modern-warfare-4/best-pc-settings/ https://playhub.com/blog/call-of-duty/modern-warfare-4-best-settings-125625 |
| MW3 | ADS Sensitivity Transition Timing | On no page read, and the file writes numbers with no names. | none |
| MW3 | Focus Behavior | One page says Hold; a second lists the option with no value. | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 |
| MW3 | Change Zoom Activation | One page each: Melee, and Sprint/Tactical Sprint/Focus under the name Change Zoom Shared Input. | https://www.oneesports.gg/call-of-duty/mouse-and-keyboard-settings-mw3-wz/ https://charlieintel.com/call-of-duty/best-modern-warfare-3-mouse-keyboard-settings-279325 |
| MW3 | Per-zoom multipliers, tactical stance multiplier | On no page read. | none |
