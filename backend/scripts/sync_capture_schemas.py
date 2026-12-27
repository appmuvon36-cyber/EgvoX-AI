"""Copy the Capture JSON Schemas into the API package, which is all that the API image contains."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "packages/json-schemas/capture"
TARGET = ROOT / "backend/domains/capture/schemas"


def main() -> None:
    TARGET.mkdir(exist_ok=True)
    wanted = {path.name: path.read_bytes() for path in SOURCE.glob("*.schema.json")}
    for path in TARGET.glob("*.schema.json"):
        if path.name not in wanted:
            path.unlink()
    for name, data in wanted.items():
        (TARGET / name).write_bytes(data)


if __name__ == "__main__":
    main()
