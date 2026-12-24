"""Derive a neutral, soft smoke mask from the project's existing explosion alpha."""
from pathlib import Path
import json
import uuid
from PIL import Image, ImageFilter

root = Path(__file__).resolve().parents[1]
folder = root / "Assets/Main/Sprites/STG/CombatFx"
source = Image.open(folder / "explosion.png").convert("RGBA")
mask = source.getchannel("A").filter(ImageFilter.GaussianBlur(3))
smoke = Image.new("RGBA", source.size, (255,255,255,0))
smoke.putalpha(mask)
smoke.save(folder / "boss_smoke.png")
meta = folder / "boss_smoke.png.meta"
if not meta.exists():
    lines = (folder / "explosion.png.meta").read_text(encoding="utf-8").splitlines()
    lines = ["guid: "+uuid.uuid5(uuid.NAMESPACE_URL,"stg-boss-smoke").hex if s.startswith("guid:") else s.rstrip() for s in lines]
    meta.write_text("\n".join(lines)+"\n",encoding="utf-8")
manifest = folder / "manifest.json"
data = json.loads(manifest.read_text(encoding="utf-8"))
if "boss_smoke.png" not in data["assets"]: data["assets"].append("boss_smoke.png")
data["boss_smoke"] = "Neutral RGB with Gaussian-blurred alpha from existing explosion.png; no reference artwork"
manifest.write_text(json.dumps(data,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
print(folder / "boss_smoke.png")
