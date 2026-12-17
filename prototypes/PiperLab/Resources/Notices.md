# Internal Piper Lab

This is a separate internal experiment, not part of LucidRead.

- sherpa-onnx 2.0.4: Apache-2.0; https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4
- ONNX Runtime 1.28.2: MIT; pinned by the upstream Swift package.
- Piper Kristin medium: https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/kristin/medium
  Upstream model card describes a US English female voice trained on approximately 11.5 hours of LibriVox recordings and labels the dataset public domain.
- Converted model: https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models
- Additional Piper John medium: https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/john/medium ; model card describes LibriVox public-domain training recordings, finetuned from Kristin.
- Additional Piper LJSpeech high: https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/ljspeech/high ; model card describes public-domain LJ Speech training data. These statements do not replace complete commercial redistribution review.
- `long-reading.txt` is an original demonstration story generated for this internal test, not an imported user book.
- English lexicon: same upstream release, lexicon-en-us.txt. Its complete provenance/redistribution terms must be reviewed before commercial distribution. No assumption that framework Apache-2.0 covers all assets.
- sherpa-onnx 2.x uses a lexicon/external phoneme frontend here; no eSpeak library is intentionally linked by this demo.

Downloaded binaries/models are ignored by Git. Record local SHA-256 in Voice/assets.json. Model public-domain dataset statements are not a blanket legal conclusion for every jurisdiction or dependency.
