# Third-party notices

StreamSetu is proprietary software, Copyright (c) 2026 Lokesh Reddy Veerabhadra (see `LICENSE`). It includes and loads software and data written by other people, under their own licences. This file lists them as they are actually built into the apps, with the copyright holder, version and licence of each. Full licence texts are in `legal/third-party-licenses/`.

How to read the "Basis" column: **Verified** means the licence was read from the shipped binary, the pinned source checkout or the package's own licence file in this repository's build. **Upstream** means the licence is the one the upstream project publishes for that component and version, and it has not yet been re-checked inside the binary; it must be confirmed against the dependency manifest of the build before each release.

Versions and builds are those pinned in this repository on 2026-12-24 (macOS 2.20.1 build 378, `macos/Package.resolved`, `ios/…/Package.resolved`, `android/dependency-lock.txt`, `macos/Scripts/fetch-libmpv.sh`).

## 1. Copyleft components (source and licence obligations apply)

| Component | Where | Version | Licence as built | Copyright holder | Basis |
|---|---|---|---|---|---|
| FFmpeg (libavcodec, libavformat, libavutil, libavfilter, libavdevice, libswscale, libswresample) | macOS app, `libmpv` stack | 9.0.1 (libavutil 61, libavcodec 63) | **GPL-2.0-or-later** (built with `--enable-gpl`, `--enable-librubberband`, `--enable-libbs2b`, `--enable-libsvtav1` and others) | FFmpeg developers | Verified (`avutil_license` string and configure line in the shipped dylibs) |
| mpv / libmpv | macOS app | IINA 1.5.1 build | **GPL-2.0-or-later as built** (`-Drubberband=enabled`, built with FFmpeg above) | mpv developers | Verified (build string in `libmpv.2.dylib`) |
| Rubber Band Library | macOS app (`librubberband.3.dylib`) | as in IINA 1.5.1 | **GPL-2.0-or-later** (a commercial licence is sold by the authors; none is held) | Particular Programs Ltd / Chris Cannam | Upstream |
| FFmpeg libraries | Fire TV / Android TV app (`dev.jdtech.mpv:libmpv` 0.4.1) | 0.4.1 | **GPL-3.0-or-later** (built with `--enable-gpl --enable-version3`, includes `libpostproc`) | FFmpeg developers | Verified (`libavutil license` string and configure line in the `.aar`) |
| mpv / libmpv | Fire TV / Android TV app | 0.4.1 | GPL as built together with the FFmpeg above | mpv developers; libmpv-android authors | Upstream |
| MPVKit (mpv, FFmpeg and dependencies, statically linked) | iOS app | 1.1.0-n9.0.2 | **LGPL-3.0-or-later** (`MPVKit` product, not `MPVKit-GPL`; mpv built with `-Dgpl=false`; FFmpeg built `--enable-version3`) | mpvkit authors; mpv, FFmpeg and other developers | Verified (package LICENSE, `libavutil license: LGPL version 3 or later`, mpv configuration string) |
| Chromaprint (vendored source, linked into the macOS executable) | macOS app | 1.6.2 | Chromaprint code MIT; contains FFmpeg-derived resampler code (`avresample`, Copyright (c) 2004 Michael Niedermayer and others), so the whole is **LGPL-2.1** | Lukas Lalinsky; FFmpeg developers | Verified (`Sources/CChromaprint/LICENSE.md`) |

Other LGPL libraries in the macOS `libmpv` stack (each dynamically loaded from `Contents/Frameworks`): libplacebo (LGPL-2.1-or-later), libsoxr (LGPL-2.1-or-later), libbluray (LGPL-2.1-or-later), libudfread (LGPL-2.1-or-later), FriBidi (LGPL-2.1-or-later). Basis: Upstream.

In the iOS static library the LGPL/GPL-dual or LGPL components are GnuTLS, Nettle/Hogweed, GMP (LGPL-3.0 or GPL-2.0), libplacebo, FriBidi and libbluray. Basis: Upstream (MPVKit `Package.swift` lists them; `Libsmbclient`, which is GPL, is only in the `MPVKit-GPL` product and is not linked).

Where the source is: FFmpeg https://ffmpeg.org (source and licence), mpv https://github.com/mpv-player/mpv, the macOS dylibs were taken unmodified from the IINA 1.5.1 release (https://github.com/iina/iina, built by https://github.com/iina/deps-buildscripts), MPVKit https://github.com/mpvkit/MPVKit (tag 1.1.0-n9.0.2), libmpv-android https://github.com/jarnedemeulemeester/libmpv-android (0.4.1), Chromaprint https://github.com/acoustid/chromaprint (1.6.2, unmodified, in `macos/Sources/CChromaprint`). The corresponding source of every GPL/LGPL component named above for the exact versions StreamSetu ships is also available on request from the contact address in `legal/contact.txt`.

## 2. Permissive components

| Component | Where | Version | Licence | Copyright holder | Basis |
|---|---|---|---|---|---|
| Sparkle (with its bundled bsdiff, sais, ed25519 and other parts, full text in section 5) | macOS app | 2.10.0 | MIT and the licences in section 5 | Andy Matuschak, Elgato Systems GmbH, Kornel Lesiński, Mayur Pawashe, C.W. Betts, Petroules Corporation, Big Nerd Ranch and others | Verified (`LICENSE` of the pinned checkout) |
| libass | macOS libmpv stack | 0.17.5 | ISC | libass contributors | Verified version, Upstream licence |
| dav1d | macOS libmpv stack | 1.5.3 | BSD-2-Clause | VideoLAN, VLC authors and dav1d authors | Verified version, Upstream licence |
| SVT-AV1 encoder library (`libSvtAv1Enc`) | macOS libmpv stack (FFmpeg `--enable-libsvtav1`) | as in IINA 1.5.1 | BSD-3-Clause-Clear with the AOMedia patent licence 1.0 | Alliance for Open Media; Intel and contributors | Upstream |
| LuaJIT, MuJS, Little CMS 2, zimg, libarchive, uchardet, libjxl, libjpeg-turbo, libwebp, libvorbis, libogg, Speex, libbs2b, FreeType, HarfBuzz, Fontconfig, Brotli, LZ4, Zstandard, libunibreak | macOS libmpv stack | as in IINA 1.5.1 | LuaJIT MIT; MuJS ISC; Little CMS MIT; zimg WTFPL; libarchive BSD-2-Clause; uchardet MPL-1.1 / GPL / LGPL (the LGPL option is used); libjxl BSD-3-Clause; libjpeg-turbo IJG, BSD-3-Clause and Zlib; libwebp BSD-3-Clause; libvorbis, libogg, Speex BSD-3-Clause; libbs2b MIT; FreeType FTL (or GPL-2.0); HarfBuzz MIT; Fontconfig MIT-style; Brotli MIT; LZ4 BSD-2-Clause; Zstandard BSD-3-Clause (or GPL-2.0); libunibreak Zlib | respective authors | Upstream |
| Swift runtime library `libswift_Concurrency.dylib` | macOS libmpv stack folder | as in IINA 1.5.1 | Apache-2.0 with Runtime Library Exception | Apple Inc. and the Swift project authors | Upstream |
| OpenSSL (Libssl, Libcrypto), libdav1d, libuavs3d, libdovi, libunibreak, lcms2, FreeType, HarfBuzz, shaderc, MoltenVK, libass, uchardet | iOS (inside MPVKit) | per MPVKit 1.1.0-n9.0.2 | OpenSSL Apache-2.0; dav1d BSD-2-Clause; uavs3d BSD-style (AVS3 licence, check before release); libdovi MIT; libunibreak Zlib; lcms2 MIT; FreeType FTL; HarfBuzz MIT; shaderc Apache-2.0; MoltenVK Apache-2.0; libass ISC; uchardet as above | respective authors | Upstream |
| AndroidX, Jetpack Compose, Material icons, Kotlin and kotlinx libraries, Dagger and Hilt 2.52, OkHttp and Okio 4.12.0 / 3.9.0, Coil 2.7.0, Accompanist 0.32.0, ZXing core 3.5.3, Guava, javax.inject, jakarta.inject, JetBrains annotations | Fire TV / Android TV app | exact versions in `android/dependency-lock.txt` | Apache-2.0 | Google LLC, JetBrains s.r.o., Square Inc., Coil contributors and the other authors of each library | Upstream (the lock file pins versions) |
| findbugs JSR-305 3.0.2 | Fire TV / Android TV app | 3.0.2 | BSD-3-Clause | Google/FindBugs project | Upstream |
| mbedTLS, dav1d and the other native libraries inside `libmpv-0.4.1.aar` | Fire TV / Android TV app | as in the `.aar` | mbedTLS Apache-2.0; others as above | respective authors | Upstream |
| Next.js | website | 16.4.6 | MIT | Vercel, Inc. | Upstream |
| React and React DOM | website | 19.3.0 | MIT | Meta Platforms, Inc. and affiliates | Upstream |
| Sora typeface (served by `next/font/google`, self-hosted by the build) | website | from Google Fonts at build time | SIL Open Font License 1.1 | The Sora Project Authors | Upstream |
| Spleeter two-stem separation model, converted unchanged to Core ML (`SpleeterVocals2.mlmodelc`) | macOS app (optional Karaoke) | official release | MIT | Deezer Research | Verified (`Resources/Notices/Spleeter-NOTICE.txt`) |

## 3. Apple software and system symbols

The Mac and iOS apps use Apple frameworks and SF Symbols under the Apple Developer Program and SF Symbols licence terms. SF Symbols are used only in the Apple apps and only as the licence permits.

## 4. Data, services and trademarks (attribution, not software licences)

| Item | Terms and attribution |
|---|---|
| The Movie Database (TMDB) | "This product uses the TMDB API but is not endorsed or certified by TMDB." Logo shown in Settings, Credits. |
| fanart.tv, TheTVDB, TVmaze, OpenSubtitles, iTunes Search API, YouTube, Last.fm, AcoustID | Used through their public interfaces; attribution as in `legal/licenses.md`. |
| TVmaze text | CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/). Not stored in the repository. |
| Wikipedia text | CC BY-SA 4.0, with a link to the source article. |
| Wikidata aliases | CC0. |
| iptv-org channel database (logos, genres) | Data from https://github.com/iptv-org (Unlicense in the upstream repository). |
| SponsorBlock segment data (optional, off by default) | Creative Commons Attribution-NonCommercial-ShareAlike 4.0, by Ajay Ramachandran and contributors (https://sponsor.ajay.app). See the compliance report: the non-commercial term is a distribution question. |
| Streaming-service names and logos in `macos/Resources/ServiceIcons` | Trademarks of their owners, shown only to identify the service. No endorsement is implied. |

## 5. Full texts that accompany specific components

### Sparkle (verbatim, `legal/third-party-licenses/Sparkle-LICENSE.txt`)

```
Copyright (c) 2006-2013 Andy Matuschak.
Copyright (c) 2009-2013 Elgato Systems GmbH.
Copyright (c) 2011-2014 Kornel Lesiński.
Copyright (c) 2015-2017 Mayur Pawashe.
Copyright (c) 2014 C.W. Betts.
Copyright (c) 2014 Petroules Corporation.
Copyright (c) 2014 Big Nerd Ranch.
All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=================
EXTERNAL LICENSES
=================

bspatch.c and bsdiff.c, from bsdiff 4.3 <http://www.daemonology.net/bsdiff/>:

Copyright 2003-2005 Colin Percival
All rights reserved

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions 
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

--

sais.c and sais.h, from sais-lite (2010/08/07) <https://sites.google.com/site/yuta256/sais>:

The sais-lite copyright is as follows:

Copyright (c) 2008-2010 Yuta Mori All Rights Reserved.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

--

Portable C implementation of Ed25519, from https://github.com/orlp/ed25519

Copyright (c) 2015 Orson Peters <orsonpeters@gmail.com>

This software is provided 'as-is', without any express or implied warranty. In no event will the
authors be held liable for any damages arising from the use of this software.

Permission is granted to anyone to use this software for any purpose, including commercial
applications, and to alter it and redistribute it freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not claim that you wrote the
   original software. If you use this software in a product, an acknowledgment in the product
   documentation would be appreciated but is not required.

2. Altered source versions must be plainly marked as such, and must not be misrepresented as
   being the original software.

3. This notice may not be removed or altered from any source distribution.

--

SUSignatureVerifier.m:

Copyright (c) 2011 Mark Hamlin.

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

```

### Licence texts included in `legal/third-party-licenses/`

`GPL-2.0.txt`, `GPL-3.0.txt`, `LGPL-2.1.txt`, `LGPL-3.0.txt`, `Apache-2.0.txt`, `OFL-1.1.txt`, `Sparkle-LICENSE.txt`. Permissive licences (MIT, ISC, BSD, Zlib) are reproduced from each upstream project with its own copyright line; where the shipped binary keeps no separate text, the licence and the holder named in the tables above govern, and the project's own licence file in its source repository (linked in section 1) is the authoritative text.

## 6. Notices that must stay with release artifacts

| Artifact | What accompanies it |
|---|---|
| macOS DMG (Apple silicon and Intel) | `Contents/Resources/ThirdPartyNotices-libmpv.txt` (from `macos/third_party/libmpv/NOTICE.txt`), `Chromaprint-NOTICE.txt`, `Models/SpleeterVocals2-NOTICE.txt`, and the in-app Settings → Legal → Open-Source Licenses page (generated from `legal/licenses.md`). |
| iOS app | The in-app Open-Source Licenses page. |
| Fire TV / Android TV app | The in-app Open-Source Licenses page. |
| Website | `web/content/legal/licenses.md` (generated). |
