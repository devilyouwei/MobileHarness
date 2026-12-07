# Icon concepts

## Minimal dark eyes candidate

The [spacing revision v5](mobile-eyes-wink-v5.png) is the current production source. Built-in ImageGen edited v4 with the [spacing prompt](mobile-eyes-wink-v5-prompt.txt) after review of the user's iOS home-screen screenshot. Both eyes are slightly smaller and substantially closer together, with more balanced side margins. Visual review estimates a combined width around 55% and side margins around 22%; these are composition observations, not Apple requirements. The opaque artwork is normalized to 1024×1024 eyes-wink.png and copied into AppIcon.png. The user's screenshot is not stored in the repository; installed appearance of this revision remains unverified.

The [enlarged chevron wink v4](mobile-eyes-wink-v4.png) follows the user's selected expression direction and enlarges the eye pair to approximately 72% of the icon width. Built-in ImageGen edited v3 with the [scale refinement prompt](mobile-eyes-wink-v4-prompt.txt). Visual review confirms increased coverage, centered composition and the rounded left-facing wink. The saved image is an opaque 1254×1254 concept; it was normalized and selected into production before being superseded by v5.

The [rounded chevron wink v3](mobile-eyes-wink-v3.png) refines option 1 with a viewer-right closed eye shaped like `<`: a left-facing rounded joint and two thick blue arms with soft tips. Built-in ImageGen edited v2 using the [preserved prompt](mobile-eyes-wink-v3-prompt.txt). Visual review confirms the requested direction, open left eye and minimal composition; the opaque square preview remains separate from production selection.

Four expression candidates extend the dark-eyes concept using built-in ImageGen, with v1 as the shared visual reference. Each is an opaque 1254×1254 preview, visually checked for a two-eye composition; none is selected into the production asset. Exact generation prompts are preserved beside each image. The shared prompt requests the app's #149EFF eye color, with generated color remaining approximate.

| Option | Candidate | Full prompt |
| --- | --- | --- |
| 1 — 俏皮眨眼 | [Wink](mobile-eyes-wink-v2.png) | [Prompt](mobile-eyes-wink-v2-prompt.txt) |
| 2 — 弯弯笑眼 | [Happy](mobile-eyes-happy-v2.png) | [Prompt](mobile-eyes-happy-v2-prompt.txt) |
| 3 — 好奇大小眼 | [Curious](mobile-eyes-curious-v2.png) | [Prompt](mobile-eyes-curious-v2-prompt.txt) |
| 4 — 坏笑眯眼 | [Mischief](mobile-eyes-mischief-v2.png) | [Prompt](mobile-eyes-mischief-v2-prompt.txt) |

[mobile-eyes-dark-v1.png](mobile-eyes-dark-v1.png) is a new opaque square candidate generated with built-in ImageGen: a near-black navy background and two rounded blue eyes, without a phone or robotic arm. The [complete prompt](mobile-eyes-dark-v1-prompt.txt) requests the native eye fill RGB(0.08, 0.62, 1.0), approximately #149EFF, from `MobileHarness/UI/Conversation/NativeCompanionSurface.swift`. Generated colors are a visual approximation, not a verified pixel-exact match. This is concept artwork; the selected production asset is unchanged. Visual review confirms the two-eye composition and absence of extra objects; native installed-icon acceptance is not part of this preview.

Purpose: visual exploration of a phone controlling a robotic body.
Design goals: landscape phone, friendly eyes and a compact robotic body; explore transparent foregrounds and complete opaque app-icon compositions while preserving the current icon's visual identity.

## Historical lamp-arm production artwork

✅ The user selected the **first** image from the v14 expression-refinement turn, preserved as [mobile-robot-lamp-arm-v14-first.png](mobile-robot-lamp-arm-v14-first.png). This historical selection was superseded by eyes-wink v4. Its prompt is the initial edit in [v14 prompts](mobile-robot-lamp-arm-v14-prompt.txt), before the second refinement. The lamp-arm production composition is its [centered revision](mobile-robot-lamp-arm-centered.png), edited with built-in ImageGen using the preserved [centering prompt](mobile-robot-lamp-arm-centered-prompt.txt). It is resized to opaque 1024×1024 [lamp-arm.png](../../MobileHarness/Resources/AppIconVariants/lamp-arm.png), selected into the AppIcon asset, and incorporated into the central phone's launch screen in the historical [laboratory banner v3](../banners/mobileharness-lab-banner-v3.png). The current [README banner](../../README.md) independently uses the enlarged blue-eye concept. Earlier designs, original production artwork and generation prompts remain preserved. Candidate status statements below describe their historical stage; the separately refined mobile-robot-lamp-arm-v14.png is not the selected design.

❌ Native icon appearance after app rebuild/installation remains separate from source-asset selection.

- ✅ `mobile-robot-transparent-v2.png`: generated PNG with alpha, revised cartoon concept.
- ❌ Final design selection and integration into the app icon assets.

Generated using the built-in image generation tool. Prompt: redesign the earlier illustration into a minimal cartoon icon foreground, with a landscape navy phone, warm orange arch eyes, white/lavender articulated robotic arm gripping from below, simplified contours and shading, no text, and a genuinely transparent PNG background.

## Futuristic revision v3

- ✅ `mobile-robot-transparent-v3.png`: transparent PNG, angular graphite articulated arm, cyan eye and joint lighting, violet accent; built-in image generation.
- ❌ Final app-icon composition and installation remain pending design selection.

Prompt: redesign the horizontal phone and arm as a compact premium cartoon sci-fi icon; replace bulbous white segments with tapered graphite/titanium Z-fold segments and a cyan elbow hub; use a slim connected cradle, expressive cyan eyes, restrained violet accents, clear silhouette, transparent alpha, no background or text.

## Restrained silver-blue revision v4

- ✅ `mobile-robot-transparent-v4.png`: silver-white compact arm, friendly pale-blue pill eyes, transparent PNG; generated with the built-in image generation tool.
- ❌ Final design approval and app icon integration.

Prompt: redesign the previous concept for a restrained Apple-ecosystem visual aesthetic: landscape phone, gentle pill-shaped blue eyes, satin silver and porcelain-white articulated arm, discreet central cradle, simplified rounded geometry and soft dimensional shading. Remove aggressive eyebrows, neon strips and angular armor. Preserve genuine transparent alpha, no text or logos.

## Bionic hand revision v5

- ✅ `mobile-robot-transparent-v5.png`: bionic hand and forearm gripping the landscape phone; silver-white materials, pale-blue accents, transparent PNG.
- ❌ Final design approval and app icon integration.

Built-in image generation prompt: preserve the silver-rimmed landscape phone and friendly pale-blue pill eyes; replace industrial cradle and arm with one anatomically coherent articulated mechanical hand, palm behind the phone, thumb on lower front rim, fingers curled beneath and behind, connected to a tapered bionic forearm. Restrained rounded silver-white design, subtle blue joints, no wires, no pedestal, genuine transparent alpha.

## Three-axis greeting revision v6

- ✅ `mobile-robot-transparent-v6.png`: complete articulated arm with three visible joints, mechanical hand holding landscape phone, winking greeting face, transparent PNG.
- ❌ Final design approval and app icon integration.

Built-in image generation prompt: recompose to show a complete silver-white robot arm from mounting base through three distinct shoulder, elbow and wrist joints, with a small articulated hand gripping the right short edge of a raised landscape phone. Show a playful wink and smile, a greeting pose, soft blue accents, simplified premium cartoon forms and genuine transparent alpha. Keep all joints visible, no cropped forearm or phone cradle.

## Minimal graphic revision v7

- ✅ `mobile-robot-transparent-v7.png`: simplified blue and pale silver-blue graphic, three circular joints, symbolic gripping hand and winking landscape phone, transparent PNG.
- ❌ Final design approval and app icon integration.

Built-in image generation prompt: radically simplify v6 into a flat geometric Apple-ecosystem-inspired brand symbol. Three circular joints and two rounded arm links, a simple hand silhouette gripping a landscape blue phone with a white wink and smile. Remove metallic texture, layered bezels, decorative lights, motion marks and mechanical detailing. Preserve complete arm and true transparent alpha.

## White lamp-arm revision v8

- ✅ [mobile-robot-lamp-arm-v8.png](mobile-robot-lamp-arm-v8.png): square opaque icon candidate edited from the currently selected original app icon using the built-in image generation tool. A complete white articulated lamp-like arm and round base support a landscape iPhone through a rear mounting pad; the screen retains two glowing blue-white happy eyes. There is no gripping hand, text or baked-in outer corner mask.
- ✅ The complete [source prompt](mobile-robot-lamp-arm-v8-prompt.txt) is preserved. The reference is `MobileHarness/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png`, which matched `original.png` when this candidate was created.
- ❌ Candidate selection, conversion to the production 1024×1024 asset and app-icon integration remain pending. The current production icon is preserved.

## Playful reversed-elbow revision v9

- ✅ [mobile-robot-lamp-arm-v9.png](mobile-robot-lamp-arm-v9.png): built-in ImageGen edit of v8 using the user's lamp screenshot solely as a pose reference. The elbow points left, the lower link rises left from the base, and the upper link rises right to the phone mount. The iPhone face tilts toward the viewer with two slightly asymmetric blue-white happy eyes; white materials, dark square background and complete round base remain.
- ✅ The complete [source prompt](mobile-robot-lamp-arm-v9-prompt.txt) is preserved. The user's reference screenshot remains outside the repository.
- ❌ Final candidate selection, production sizing and app-icon integration remain pending; previous variants and the production icon are preserved.

## Screen-aligned eyes revision v10

- ✅ [mobile-robot-lamp-arm-v10.png](mobile-robot-lamp-arm-v10.png): built-in ImageGen edit of v9 correcting the happy eyes to a shared row along the display's long axis. The phone retains its tilted pose, and the left-bending white arm, base, materials and background are preserved. Visual review followed an additional targeted eye-alignment refinement.
- ✅ Both the initial edit and refinement [prompts](mobile-robot-lamp-arm-v10-prompt.txt) are preserved.
- ❌ Final selection, production sizing and app-icon integration remain pending. Historical candidates and the production icon remain preserved.

## Hidden rear magnetic mount revision v11

- ✅ [mobile-robot-lamp-arm-v11.png](mobile-robot-lamp-arm-v11.png): built-in ImageGen edit of v10. The iPhone sits in front of the uppermost arm joint and attaches magnetically at its back. The upper link disappears behind the phone; the wrist disk and underside cradle are no longer visible. Only the elbow and base hinge remain exposed, while the tilted phone and screen-aligned eyes are retained.
- ✅ The complete [source prompt](mobile-robot-lamp-arm-v11-prompt.txt) is preserved. The rear magnetic connection is a concept-art design, not an implemented hardware attachment.
- ❌ Final selection, production sizing and app-icon integration remain pending; earlier artwork and the current production icon remain preserved.

## Blue wink and forward reach revision v12

- ✅ [mobile-robot-lamp-arm-v12.png](mobile-robot-lamp-arm-v12.png): built-in ImageGen edit of v11, referencing the user's app screenshot for the cheeky filled blue open eye, narrow winking eyelid and multicolor screen-edge glow. The eyes follow the tilted screen plane. Slight elbow enlargement, hinge depth and link foreshortening give the white arm a forward reach; the top magnetic wrist stays hidden behind the phone.
- ✅ Both the initial edit and targeted alignment/depth refinement [prompts](mobile-robot-lamp-arm-v12-prompt.txt) are preserved. The screenshot remains outside the repository; its text and interface controls are not reproduced in the icon.
- ❌ Final selection, production sizing and app-icon integration remain pending; previous candidates and the production icon are preserved.

## Clean-screen blue wink revision v13

- ✅ [mobile-robot-lamp-arm-v13.png](mobile-robot-lamp-arm-v13.png): built-in ImageGen edit of v12 removing the multicolor screen-perimeter halo. Only the user's reference eye shapes and blue color remain on the dark display. Phone tilt, hidden rear magnetic mount, white arm's forward reach and complete base are retained; cool hardware highlights remain distinct from a screen border.
- ✅ The complete [source prompt](mobile-robot-lamp-arm-v13-prompt.txt) is preserved.
- ❌ Final selection, production sizing and app-icon integration remain pending; earlier candidates and the current production icon are preserved.

## Expressive lifted wink revision v14

- ✅ [mobile-robot-lamp-arm-v14.png](mobile-robot-lamp-arm-v14.png): built-in ImageGen expression refinement of v13. The cyan right eyelid rises from its lower inner/left end to its higher outer/right end, giving the open-eye/wink pair a cheekier expression. Phone tilt, clean dark display, hidden rear magnetic mount, forward-reaching white arm and complete base remain.
- ✅ The initial expression edit and targeted right-eyelid refinement [prompts](mobile-robot-lamp-arm-v14-prompt.txt) are preserved; the final image was visually checked for the lifted outer corner.
- ❌ Final selection, production sizing and app-icon integration remain pending; previous candidates and the production icon are preserved.
