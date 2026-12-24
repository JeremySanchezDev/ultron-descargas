"""Speak with Ultron's voice, then listen to that audio with the installed ears."""
import asyncio, io, sys, time
import numpy as np
import edge_tts
from faster_whisper import WhisperModel
from faster_whisper.audio import decode_audio
import ultron
from ultron import ultron_desktop as desk, ultron_voice

print("instalado en:", sys.prefix)

async def say(text, voice="es-MX-JorgeNeural"):
    data = b""
    async for chunk in edge_tts.Communicate(text, voice).stream():
        if chunk["type"] == "audio":
            data += chunk["data"]
    return decode_audio(io.BytesIO(data), sampling_rate=16000)

t = time.time()
audio, rate = ultron_voice.synth("Hola, soy Ultron. Estoy listo.", None, None)
print(f"voz Ultron: {len(audio)/rate:.1f} s de audio en {time.time()-t:.1f} s")
t = time.time()
wake = WhisperModel("tiny", device="cpu", compute_type="int8", cpu_threads=2)
stt = WhisperModel("base", device="cpu", compute_type="int8", cpu_threads=desk._STT_THREADS)
print(f"modelos cargados en {time.time()-t:.1f} s")
for phrase, expected in (("Ultron, ¿qué hora es?", True), ("Oye Ultron, abre la calculadora.", True), ("Mañana vamos a comer en casa de mi tía.", False)):
    clip = asyncio.run(say(phrase))
    t = time.time()
    hit = desk.Ears.is_wake(wake, clip[: 16000 * 2])
    text = " ".join(s.text for s in stt.transcribe(clip, language="es")[0]).strip()
    print(f"{'OK ' if hit == expected else 'MAL'} despierta={hit} oye={text!r} ({time.time()-t:.1f} s)")
