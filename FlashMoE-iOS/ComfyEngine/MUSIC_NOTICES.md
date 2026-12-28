# Music engine: where the code comes from

`Sources/ComfyEngine/Music` is a Swift port of the `ace_music` model in
[mlx-audio](https://pypi.org/project/mlx-audio/0.6.13/) 0.6.13 (MIT, Copyright © 2024 Prince Canuma,
Copyright © 2026 Neywa Labs Inc.). Its files are themselves adapted from
[ACE-Music/ACE-Music-V1-Flash](https://huggingface.co/ACE-Music/ACE-Music-V1-Flash), whose code is under the
[Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). Changed here: written in Swift, one model in
memory at a time, and the sound model packed on the phone. The Gated DeltaNet kernel in `MusicTower.swift` is
from mlx-lm (MIT, Copyright © 2023 Apple Inc.).

No model weights are in this repository. The model is
[ACE Music](https://acemusic.ai) v1 Flash, which has its own licence: see its page on Hugging Face.

MIT License

Copyright (c) 2024 Prince Canuma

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
