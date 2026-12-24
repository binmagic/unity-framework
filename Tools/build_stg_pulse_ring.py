"""Generate a neutral, thin UI energy ring; no reference-game artwork is used."""
from pathlib import Path
import math
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "Assets/Main/Sprites/STG/CombatFx/pulse_ring.png"


def main():
    size = 256
    image = Image.new("RGBA", (size, size))
    pixels = image.load()
    for y in range(size):
        for x in range(size):
            distance = abs(math.hypot(x - 127.5, y - 127.5) - 124)
            # Narrow white rim and a restrained halo; the centre stays clear.
            alpha = min(1, .88 * math.exp(-distance**2 / 5) + .16 * math.exp(-distance**2 / 65))
            pixels[x, y] = (255, 255, 255, round(255 * alpha))
    image.save(OUTPUT)
    print(OUTPUT)


if __name__ == "__main__":
    main()
