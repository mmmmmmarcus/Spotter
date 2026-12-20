# Third-Party Notices

## Capso

Spotter's Screenshot plugin adapts the non-activating capture-overlay and display-filtered
ScreenCaptureKit architecture from [Capso](https://github.com/lzhgus/Capso), revision
`81c7ce50023b9b56d5b1ab569f0abd4551fcf2b1`.

Capso is Copyright © 2026 lzhgus and licensed under the Business Source License 1.1 with an
Additional Use Grant. Spotter is not a Screen Capture Service and is distributed non-commercially.
The complete license is retained at
[`Spotter/Plugins/Screenshot/Capso-BSL-1.1.txt`](Spotter/Plugins/Screenshot/Capso-BSL-1.1.txt) and
embedded in the application bundle.

## Tinycast

The Raycast extension runtime and the Translate plugin's Apple Translation provider adapt sources
from [Tinycast](https://github.com/abue-ammar/tinycast), Copyright © Tinycast's contributors and
licensed under GNU AGPL v3, the same license as Spotter. Revisions, adapted files and Spotter's
changes are recorded in [`docs/vendor/tinycast-extensions.md`](docs/vendor/tinycast-extensions.md);
the upstream license is retained as [`docs/vendor/Tinycast-LICENSE.txt`](docs/vendor/Tinycast-LICENSE.txt).

The launcher's Han, kana and Hangul name readings (`SearchReading` in
`Spotter/Core/SearchRelevance.swift`) adapt Tinycast's `ScriptRomanization`, under the same license;
see [`docs/vendor/tinycast-launcher.md`](docs/vendor/tinycast-launcher.md).

File Search's filename index (`Spotter/Plugins/FileSearch/`) adapts Tinycast's Search Files index,
under the same license; see [`docs/vendor/tinycast-file-search.md`](docs/vendor/tinycast-file-search.md).

## fsearch

Tinycast's file index, and so Spotter's, follows the design of
[fsearch](https://github.com/noahdunnagan/fsearch) by Noah Dunnagan: the `getattrlistbulk` crawl,
the block-ordered index with interned names, folder-only fields and parents taken from block starts,
and live updates from FSEvents as a dead-entry bitset plus an overlay. Its licence notice:

```
MIT License

Copyright (c) 2026 Noah Dunnagan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Natural Earth

The World Clock land silhouette is derived from Natural Earth 1:110m land polygons (version 4.0.0),
projected equirectangularly and rounded to two decimal places by `Tools/gen-world-clock-map.py`.
All Natural Earth vector and raster data is in the public domain.

- Source: https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_110m_land.geojson
- Dataset: https://www.naturalearthdata.com/downloads/110m-physical-vectors/110m-land/
- Terms: https://www.naturalearthdata.com/about/terms-of-use/

Solar day/night geometry uses the approximation documented by NOAA:
https://gml.noaa.gov/grad/solcalc/solareqns.PDF
