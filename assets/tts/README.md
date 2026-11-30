# Speech assets: sources and licenses

None of these files were made for this project except where noted. They are included because their licenses allow
redistribution; each license is listed here.

| file | source | license |
|---|---|---|
| `bm_lewis.bin` | the `bm_lewis` voice from [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), stored as raw little-endian float32 | Apache-2.0 (`LICENSE-Apache-2.0.txt`) |
| `vocab.json` | Kokoro-82M phoneme vocabulary | Apache-2.0 (`LICENSE-Apache-2.0.txt`) |
| `piper-voices.json` | the voice index (`voices.json`) from [rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices) | see the piper-voices repository |
| `libritts_r-speakers.txt` | speaker list of the `en_US-libritts_r-medium` Piper voice | see below |
| `voices/en_US-libritts_r-medium.onnx.json` | config of the `en_US-libritts_r-medium` Piper voice | see below |
| `voices/en_US-libritts_r-medium.onnx` | the bundled Piper voice (about 75 MB) | see below |
| `espeak-data/espeak-ng-data/` | data files from [espeak-ng](https://github.com/espeak-ng/espeak-ng) 1.52.0 | GPL-3.0 (`espeak-data/COPYING`) |

The `en_US-libritts_r-medium` Piper voice is trained on the LibriTTS-R dataset. Its license is stated in the
`MODEL_CARD` file next to the model in the piper-voices repository
(`en/en_US/libritts_r/medium/MODEL_CARD`); read it before redistributing the model.

The Kokoro model itself (about 310 MB) is not bundled: the app downloads `kokoro-v1.0.onnx` from the
[kokoro-onnx releases](https://github.com/thewh1teagle/kokoro-onnx/releases) on first use and checks its hash.
