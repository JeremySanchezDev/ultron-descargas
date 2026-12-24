"""Run the installed desktop app with a simulated microphone and speakers.

Nothing is captured from the real microphone and nothing is played aloud.
"""
import asyncio, collections, ctypes, ctypes.wintypes, io, os, sys, threading, time, types
import numpy as np
import edge_tts
from faster_whisper.audio import decode_audio

PHRASE = sys.argv[1] if len(sys.argv) > 1 else "Ultron, ¿cuánto es doce por doce?"

async def say(text):
    data = b""
    async for chunk in edge_tts.Communicate(text, "es-MX-JorgeNeural").stream():
        if chunk["type"] == "audio":
            data += chunk["data"]
    return data

def clip(text):
    audio = decode_audio(io.BytesIO(asyncio.run(say(text))), sampling_rate=16000)
    return (np.clip(audio, -1, 1) * 32767 * 0.8).astype(np.int16)

speech = clip(PHRASE)
ask_window = clip("Ultron, abre tu interfaz.")

rng = np.random.default_rng(1)
queue = collections.deque()
played = []          # (when, seconds) of everything sent to the "speakers"
playing_until = [0.0]
MIC = {"name": "Microfono de prueba", "max_input_channels": 1, "max_output_channels": 2, "hostapi": 0, "default_samplerate": 16000.0}
fake = types.ModuleType("sounddevice")
fake.query_hostapis = lambda: [{"name": "MME"}]
fake.query_devices = lambda device=None, kind=None: MIC if device is not None else [MIC]
fake.default = types.SimpleNamespace(device=[0, 0])

class InputStream:
    read_available = 0
    def __init__(self, **kw): self.next = time.monotonic()
    def __enter__(self): return self
    def __exit__(self, *a): return False
    def read(self, n):
        self.next = max(self.next + n / 16000, time.monotonic() - 1)
        time.sleep(max(0.0, self.next - time.monotonic()))
        out = (rng.normal(0, 30, n)).astype(np.int16)
        if queue:
            part = queue.popleft()
            out[: len(part)] = part
        return out.reshape(-1, 1), False

def play(data, rate):
    seconds = len(data) / rate
    played.append((time.monotonic(), seconds))
    playing_until[0] = time.monotonic() + seconds

fake.InputStream = InputStream
fake.play = play
fake.get_stream = lambda: type("S", (), {"active": property(lambda self: time.monotonic() < playing_until[0])})()
fake.stop = lambda: None
sys.modules["sounddevice"] = fake

import psutil
import ultron
from ultron import ultron_desktop as desk

log = desk.HOME_DIR / "desktop.log"

# The window and the notices are only recorded: nothing opens on this screen.
OPENED, TOLD = [], []
desk.open_hud = lambda on_wait=None: OPENED.append(time.monotonic())
desk.UltronApp.tell = lambda self, text: TOLD.append(text)
sys.argv = [sys.argv[0], "--open"]  # as when the person opens Ultron

def speak(samples):
    for i in range(0, len(samples), desk.CHUNK):
        queue.append(samples[i : i + desk.CHUNK])
    while queue:
        time.sleep(0.05)

def windows():
    found = []
    @ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.wintypes.HWND, ctypes.wintypes.LPARAM)
    def each(hwnd, _):
        pid = ctypes.wintypes.DWORD()
        ctypes.windll.user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if pid.value == os.getpid() and ctypes.windll.user32.IsWindowVisible(hwnd):
            buf = ctypes.create_unicode_buffer(120)
            ctypes.windll.user32.GetClassNameW(hwnd, buf, 120)
            found.append(buf.value)
        return True
    ctypes.windll.user32.EnumWindows(each, 0)
    return found

OLD = len(log.read_text(encoding="utf-8", errors="replace")) if log.exists() else 0

def wait_for(text, seconds, start=OLD):
    end = time.time() + seconds
    while time.time() < end:
        if log.exists() and text in log.read_text(encoding="utf-8", errors="replace")[start:]:
            return True
        time.sleep(0.5)
    return False

def drive():
    t0 = time.time()
    try:
        ok = wait_for("Listening on", 420)
        print(f"escuchando: {ok} a los {time.time()-t0:.0f} s", flush=True)
        time.sleep(25)  # let the noise floor settle and the greeting finish
        print("ventanas visibles del proceso:", windows(), flush=True)
        before = len(played)
        print("al arrancar se abrio la ventana:", bool(OPENED), "| avisos:", TOLD, flush=True)
        speak(speech)
        ended = time.monotonic()
        while time.monotonic() - ended < 120 and len(played) == before:
            time.sleep(0.1)
        if len(played) > before:
            print(f"respuesta hablada: primera frase {played[before][0]-ended:.1f} s despues de callar", flush=True)
            time.sleep(12)
            print(f"frases dichas: {len(played)-before}, {sum(s for _, s in played[before:]):.1f} s de audio", flush=True)
        else:
            print("MAL: no hubo respuesta hablada", flush=True)
        while time.monotonic() < playing_until[0]:
            time.sleep(0.2)
        time.sleep(3)
        before, asked = len(played), len(OPENED)
        speak(ask_window)
        ended = time.monotonic()
        while time.monotonic() - ended < 60 and (len(OPENED) == asked or len(played) == before):
            time.sleep(0.05)
        opened = OPENED[asked] - ended if len(OPENED) > asked else None
        spoken = played[before][0] - ended if len(played) > before else None
        print(
            f"«abre tu interfaz»: {f'ventana pedida a los {opened:.1f} s' if opened is not None else 'MAL la ventana no se pidio'}, "
            f"contesta a los {spoken:.1f} s" if spoken is not None else "MAL no contesto",
            flush=True,
        )
    finally:
        text = log.read_text(encoding="utf-8", errors="replace") if log.exists() else ""
        print("--- desktop.log")
        print("\n".join(line[20:220] for line in text.splitlines()[-30:]))
        me = psutil.Process()
        parts = [(p.name(), p.memory_info().rss / 2**20) for p in [me, *me.children(recursive=True)] if p.is_running()]
        print("RAM total: %.0f MB  (%s)" % (sum(m for _, m in parts), ", ".join(f"{n} {m:.0f}" for n, m in parts if m > 15)))
        print("--- procesos propios que se cierran")
        for p in psutil.Process().children(recursive=True):
            print(" ", p.name())
            try: p.kill()
            except psutil.Error: pass
        sys.stdout.flush()
        os._exit(0)

threading.Thread(target=drive, daemon=True).start()
print("instalado en:", sys.prefix, "| compilado:", "__compiled__" in vars(desk), flush=True)
desk.main()
