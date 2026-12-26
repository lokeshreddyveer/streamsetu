# Open-Source Licenses

StreamSetu is built with software from other people. Thank you to everyone who made it.

## Video playback engines

StreamSetu's own code is proprietary. The playback libraries below are separate programs by other people, under their own licences, and those licences apply to them. Nothing in the StreamSetu licence takes away rights you have under them.

- **Mac app.** The optional playback engine is **mpv** and **libmpv** with FFmpeg 9.0.1, taken unmodified from the IINA 1.5.1 release and kept in the app's Frameworks folder. As built, **FFmpeg and mpv are licensed under the GNU General Public License, version 2 or later** (FFmpeg is configured with `--enable-gpl`, and mpv is built with Rubber Band, also GPL-2.0-or-later). Also in that folder: **libplacebo, libsoxr, libbluray, libudfread and FriBidi** (LGPL 2.1 or later), **libass** (ISC), **dav1d** (BSD 2-clause), **SVT-AV1** (BSD 3-clause Clear and the AOMedia patent licence), **LuaJIT, Little CMS, HarfBuzz, Fontconfig, Brotli, libbs2b** (MIT), **MuJS** (ISC), **FreeType** (FreeType Licence), **libwebp, libjxl, libvorbis, libogg, Speex** (BSD 3-clause), **libarchive, LZ4, Zstandard** (BSD), **zimg** (WTFPL), **uchardet** (MPL, GPL or LGPL; the LGPL option is used), **libjpeg-turbo** (IJG, BSD, Zlib) and **libunibreak** (Zlib). The full list, the licence texts and the source offer are in the file ThirdPartyNotices-libmpv.txt inside the app.
- **iPhone and iPad app.** Playback uses **MPVKit** 1.1.0 (https://github.com/mpvkit/MPVKit), the LGPL build, which statically contains mpv (built without GPL parts) and FFmpeg 9.0.2, licensed under the **GNU Lesser General Public License, version 3 or later**, with libplacebo, libass, dav1d, GnuTLS, Nettle, GMP, OpenSSL, FreeType, HarfBuzz, FriBidi, Little CMS and others under their own licences.
- **Fire TV and Android TV app.** Playback uses **libmpv-android** 0.4.1, which contains mpv and FFmpeg licensed under the **GNU General Public License, version 3 or later** as built, with mbed TLS and dav1d.
- **Audio fingerprinting (Mac app).** **Chromaprint** 1.6.2 (Copyright (c) 2010-2016 Lukas Lalinsky) is included unmodified. Its own code is MIT; it contains parts of FFmpeg, so as a whole it is **LGPL 2.1**. https://acoustid.org/chromaprint

The source code of the GPL and LGPL components, for the versions this app uses, is available from the project sites (https://mpv.io, https://ffmpeg.org, https://github.com/iina/iina, https://github.com/mpvkit/MPVKit, https://github.com/jarnedemeulemeester/libmpv-android, https://github.com/acoustid/chromaprint) and on request at the contact address on the Privacy Policy. The complete licence texts and a full component list are in the file THIRD_PARTY_NOTICES.md and the legal/third-party-licenses folder of the source package.

## Updates and build tools

- **Sparkle** (Mac app only, for self-updates). Copyright (c) 2006-2013 Andy Matuschak, (c) 2009-2013 Elgato Labs, (c) 2011-2014 Kornel Lesiński and others. Released under the MIT licence: permission is granted, free of charge, to use, copy, modify, merge, publish, distribute, sublicense and sell copies of the software, provided the copyright notice and this permission notice are included in all copies. The software is provided "as is", without warranty of any kind. https://sparkle-project.org
- **swift-syntax** (Apache 2.0) is used only as a build-time tool dependency. It is not part of the app you install.

## Services and data


- **The Movie Database (TMDB).** This product uses the TMDB API but is not endorsed or certified by TMDB. The TMDB logo is shown in Settings, under Credits. https://www.themoviedb.org
- **fanart.tv.** Artwork from fanart.tv. https://fanart.tv
- **TheTVDB.** Metadata provided by TheTVDB.com. Please consider adding missing information or subscribing. https://thetvdb.com
- **TVmaze.** Episode and schedule data from TVmaze (https://www.tvmaze.com), licensed under Creative Commons Attribution-ShareAlike 4.0 (https://creativecommons.org/licenses/by-sa/4.0/). TVmaze text is not included in shared exports.
- **iptv-org.** Channel logos and genres from the iptv-org public channel database. https://github.com/iptv-org
- **Wikidata.** Aliases: Wikidata, CC0. Alternative titles in many languages come from Wikidata, released to the public domain under CC0. https://www.wikidata.org
- **OpenSubtitles.** Subtitles from OpenSubtitles. https://www.opensubtitles.com
- **Wikipedia** text is used under CC BY-SA, with a link to the article.
- **Apple iTunes Search API** and **iCloud**, used under Apple's terms.
- **YouTube** embedded player, used under YouTube's terms.
- **SponsorBlock** (Mac app, optional, off by default). The sponsor-segment times come from SponsorBlock, by Ajay Ramachandran and contributors (https://sponsor.ajay.app), whose database and API are licensed under Creative Commons Attribution-NonCommercial-ShareAlike 4.0 (CC BY-NC-SA 4.0, https://creativecommons.org/licenses/by-nc-sa/4.0/). StreamSetu stays free of charge and does not sell this data; if that ever changes, permission must first be asked from the SponsorBlock author. The licence applies to the data, not to StreamSetu's own code. The data is read only while you watch, is not changed, and is kept in memory only.
- **Service names and logos** are trademarks of their owners, shown only to identify the service.

## On-device models

- **Spleeter** (Mac app, Karaoke, off by default). The model that takes the vocals out of a song is Deezer's Spleeter two-stem separator, converted to Core ML and included in the app. It runs on your device and sends nothing anywhere. Copyright (c) 2019-present, Deezer SA. Released under the MIT licence: permission is granted, free of charge, to use, copy, modify, merge, publish, distribute, sublicense and sell copies of the software, provided the copyright notice and this permission notice are included in all copies or substantial portions of it. The software is provided "as is", without warranty of any kind, express or implied, including but not limited to the warranties of merchantability, fitness for a particular purpose and noninfringement; in no event shall the authors or copyright holders be liable for any claim, damages or other liability arising from, out of or in connection with the software or its use. https://github.com/deezer/spleeter

## Website

The StreamSetu website is built with **Next.js** (MIT, Vercel, Inc.) and **React** (MIT, Meta Platforms, Inc. and affiliates), and uses the **Sora** typeface, licensed under the SIL Open Font License 1.1 (Copyright The Sora Project Authors).
