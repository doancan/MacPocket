# Third-party notices

MacPocket itself is licensed under the MIT License (see `LICENSE`). All components below are
compatible with it.

MacPocket includes or depends on the following third-party software and data.
License texts for bundled code ship in the app under `Contents/Resources/Licenses`.

| Component | Use | License |
| --- | --- | --- |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | In-app updates | MIT (see the Sparkle repository for bundled component licenses) |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) 2.4.0 | Global shortcut recorder, vendored in `Packages/KeyboardShortcuts` | MIT, © Sindre Sorhus (`Packages/KeyboardShortcuts/license`) |
| [gas](https://github.com/gilador/gas) (revision recorded in `Packages/AIUsageKit/UPSTREAM.json`) | AI provider usage transport and decoders, adapted as `AIUsageKit` | MIT (`Packages/AIUsageKit/LICENSE`) |
| [CoreMark](https://github.com/eembc/coremark) (revision recorded in `Sources/CCoreMark/UPSTREAM.json`) | CPU benchmark, vendored unmodified in `Sources/CCoreMark` | Apache License 2.0 with the CoreMark Acceptable Use Agreement (`Sources/CCoreMark/LICENSE.md`). CoreMark® is a registered trademark of the Embedded Microprocessor Benchmark Consortium (EEMBC) |
| IEEE OUI registries | Offline manufacturer lookup (`Resources/oui.tsv.lzfse`) | Public registry data |
| [MACLookup](https://maclookup.app) database ([download page](https://maclookup.app/downloads/json-database)) | Offline manufacturer lookup (`Resources/maclookup.tsv.lzfse`, converted from the JSON download). Data courtesy of MACLookup, which compiles it from the public IEEE registries and other databases | The [terms](https://maclookup.app/terms-and-conditions) (last updated May 2026) grant a revocable right to use the service's data in applications and recommend attributing MACLookup when redistributing it; they do not mention bundling an offline copy, so this attribution is given and the copy can be removed on request. Without it the app falls back to `Resources/oui.tsv.lzfse` (public IEEE data) alone |
| Provider logos | Claude and OpenAI marks in the AI usage UI | Trademarks of their owners, used to identify the services |
