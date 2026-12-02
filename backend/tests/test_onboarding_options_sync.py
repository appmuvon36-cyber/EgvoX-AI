"""Option values and ISO country codes must be identical in the backend validators and the web/native label files."""
import re
from pathlib import Path

from shared import onboarding_options as opts
from shared.countries import ISO_COUNTRY_CODES

ROOT = Path(__file__).resolve().parents[2]
TS_OPTIONS = (ROOT / "lib/onboarding-options.ts").read_text()
TS_COUNTRIES = (ROOT / "lib/countries.ts").read_text()
SETS = ("DEVICE_TYPES", "PHONE_PLATFORMS", "MOUNTS", "RESOLUTIONS", "FRAME_RATES", "CAPTURE_FEATURES", "ENVIRONMENTS",
        "ANNOTATION_TYPES", "ANNOTATION_TOOLS", "QA_TYPES", "LANGUAGES", "USE_CASES", "MODALITIES", "DELIVERY_FORMATS")


def _ts_values(name: str) -> list[str]:
    m = re.search(rf"export const {name}: Opt\[\] = \[(.*?)\n?\];", TS_OPTIONS, re.S)
    assert m, f"{name} missing in lib/onboarding-options.ts"
    return re.findall(r"\[\s*'([^']+)',\s*'[^']*',\s*'[^']*'\s*\]", m.group(1))


def test_option_sets_match_backend():
    for name in SETS:
        assert _ts_values(name) == list(getattr(opts, name)), name


def test_country_codes_match_backend():
    m = re.search(r"ISO_COUNTRY_CODES = '([A-Z ]+)'", TS_COUNTRIES)
    assert m
    ts = m.group(1).split()
    assert len(ts) == 249 and set(ts) == set(ISO_COUNTRY_CODES)
