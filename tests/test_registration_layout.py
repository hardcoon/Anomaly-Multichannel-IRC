"""Validate registration resources without changing the existing sign-in form."""
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

root = Path(sys.argv[1]).resolve()
relative = "gamedata/configs/ui/pda_irc_chat_16.xml"
before = ET.fromstring(subprocess.check_output(["git", "show", "HEAD:" + relative], cwd=root))
after = ET.parse(root / relative).getroot()
assert ET.tostring(before.find("login")) == ET.tostring(after.find("login")), "Existing sign-in layout changed"
window = after.find("registration_window")
assert window is not None and len(window.findall("page_1")) == 1
assert all(window.find("page_" + str(i)) is not None for i in range(1, 5))
assert window.find("language_ru") is None and window.find("language_en") is None, "Duplicate registration language switch"
settings_material = after.find("settings/nick/texture")
for page, field in ((1, "nick"), (2, "password"), (2, "email"), (3, "command")):
    box = window.find(f"page_{page}/{field}_box")
    assert box.find("texture").attrib == settings_material.attrib, "Registration field lost the settings material"
    assert box.find("texture").text == settings_material.text and box.attrib["height"] == "27"
    assert window.find(f"page_{page}/{field}_border") is None, "Extra field border differs from settings"
assert after.find("registration_shade/texture").attrib == after.find("settings_shade/texture").attrib
assert after.find("registration_shade/texture").text == after.find("settings_shade/texture").text
assert window.find("page_2/eye") is None and window.find("page_2/eye_hide") is None
assert all(window.find("page_2/password_hitbox").attrib[key] == window.find("page_2/password_box").attrib[key]
           for key in ("x", "y", "width", "height"))

textures = set()
for descriptor in (root / "gamedata/configs/ui/textures_descr").glob("*.xml"):
    textures.update(node.attrib["id"] for node in ET.parse(descriptor).iter("texture") if "id" in node.attrib)
for node in window.iter():
    if node.tag.startswith("texture") and node.text and node.text.strip().startswith("ui_pf_"):
        name = node.text.strip()
        assert name in textures or all(name + "_" + state in textures for state in "ehtd"), "Missing atlas texture: " + name
assert not subprocess.check_output(["git", "diff", "--name-only", "--", "gamedata/textures"], cwd=root), "Existing atlas was edited"

languages = []
for language in ("rus", "eng"):
    data = (root / f"gamedata/configs/text/{language}/st_pf_irc_registration.xml").read_bytes()
    assert b'windows-1251' in data.lower(), "Game XML encoding changed"
    document = ET.fromstring(data)
    values = {node.attrib["id"]: node.findtext("text") for node in document.findall("string")}
    assert len(values) == len(document.findall("string")), "Duplicate localization ID"
    assert all(values.values()), "Empty translation"
    languages.append(values)
assert languages[0].keys() == languages[1].keys(), "Incomplete RU/EN localization"
codes = set()
for source in [root / "tools/pf_irc_bridge/PfIrcBridge/RegistrationSession.cs",
               root / "tools/pf_irc_bridge/PfIrcBridge/Program.cs",
               root / "gamedata/scripts/pf_irc_chat_registration.script"]:
    codes.update(re.findall(r'"(reg_[a-z_]+)"', source.read_text(encoding="utf-8")))
assert all("pf_irc_" + code in languages[0] for code in codes), "Untranslated registration state"
for node in window.iter("text"):
    if node.text and node.text.startswith("pf_irc_reg_"):
        assert node.text in languages[0], "Untranslated registration label"
print(f"PASS registration layout: sign-in unchanged; existing atlases only; four native pages; {len(languages[0])} CP1251 RU/EN strings")
