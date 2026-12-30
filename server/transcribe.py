"""Local Whisper worker. stdin is mono 16 kHz PCM. stdout is UTF-8 text."""
import os
import sys

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

import numpy as np
from faster_whisper import WhisperModel

model_path, language = sys.argv[1:]
audio = np.frombuffer(sys.stdin.buffer.read(), dtype="<i2").astype(np.float32) / 32768
model = WhisperModel(model_path, device="cpu", compute_type="int8", cpu_threads=4, local_files_only=True)
segments, _ = model.transcribe(
    audio,
    language=None if language == "auto" else language,
    beam_size=3,
    condition_on_previous_text=False,
    vad_filter=True,
    vad_parameters={"min_silence_duration_ms": 600, "min_speech_duration_ms": 150},
)
text = " ".join(segment.text.strip() for segment in segments)
sys.stdout.buffer.write(text.encode("utf-8"))
