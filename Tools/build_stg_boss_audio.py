"""Build original, deterministic short Boss cues from oscillators and filtered noise."""
from pathlib import Path
import json
import uuid
import wave
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Assets/Main/Sound/Effect/STGGate"
RATE = 44100


def cue(name, duration, seed):
    t = np.arange(round(duration * RATE)) / RATE
    p = t / duration
    rng = np.random.default_rng(seed)
    noise = rng.normal(0, 1, len(t))
    low = np.convolve(noise, np.ones(41) / 41, mode="same")
    def tone(start, end):
        return np.sin(2 * np.pi * (start * t + (end - start) * t * p / 2))
    if name == "charge":
        y = (tone(170, 760) + .25 * tone(340, 1520)) * p**.7 + low * .16
        y *= np.sin(np.pi * p)**.45
    elif name == "volley":
        y = (tone(290, 85) * .7 + low * 2 + noise * .08) * np.exp(-p * 7)
    elif name == "shield_break":
        y = (tone(1700, 380) * .3 + tone(2130, 520) * .18 + noise * .2) * np.exp(-p * 5)
        y += low * .7 * np.exp(-p * 9)
    elif name == "defeat":
        y = (low * 3 + tone(85, 34) * .7) * np.exp(-p * 4)
        for at in [.15, .32, .48]:
            q = np.maximum(0, t-at)
            y += (t >= at) * (low * 1.6 + tone(120, 40) * .2) * np.exp(-q * 20)
    elif name == "phase":
        y = (tone(100, 210) * .7 + tone(200, 420) * .2 + low) * np.sin(np.pi*p)**.6
        y += (low * 1.2 + tone(160, 55)*.4) * np.exp(-p*9)
    else:
        y = (tone(120, 55) * .75 + low * 1.6) * np.exp(-p * 4)
    # Gentle end ramps and common peak headroom avoid clicks and clipping.
    y *= np.minimum(1,t/.008) * np.minimum(1,(duration-t)/.025)
    y *= .78 / max(.01,np.max(np.abs(y)))
    return y


def main():
    durations = dict(entry=.48, charge=.48, volley=.19, phase=.55, shield_break=.36, defeat=.82)
    template = (OUT / "enemy_charge.mp3.meta").read_text(encoding="utf-8")
    for i,(name,duration) in enumerate(durations.items()):
        path = OUT / ("boss_"+name+".wav")
        signal = cue(name,duration,702+i)
        with wave.open(str(path),"wb") as f:
            f.setparams((1,2,RATE,0,"NONE","not compressed"))
            f.writeframes((signal*32767).astype("<i2").tobytes())
        meta = path.with_suffix(".wav.meta")
        if not meta.exists():
            lines = template.splitlines()
            lines = ["guid: "+uuid.uuid5(uuid.NAMESPACE_URL,"stg-boss-audio/"+name).hex if s.startswith("guid:") else s.rstrip() for s in lines]
            meta.write_text("\n".join(lines)+"\n",encoding="utf-8")
        print(path.name, duration, "peak",round(float(np.max(np.abs(signal))),3))
    manifest = {"method":"Original procedural synthesis; deterministic oscillators and filtered noise; mono PCM16 44100Hz", "durations":durations}
    (OUT/"boss_audio_manifest.json").write_text(json.dumps(manifest,indent=2)+"\n",encoding="utf-8")


if __name__ == "__main__":
    main()
