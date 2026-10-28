from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

root = Path(sys.argv[1]).resolve()
layout = ET.parse(root / "gamedata/configs/ui/pda_irc_chat_16.xml").getroot()
login = layout.find("login")
assert login is not None
nick, password = login.find("nick_box"), login.find("password_box")
assert nick.attrib["x"] == password.attrib["x"]
assert nick.attrib["width"] == password.attrib["width"] == "240"
assert float(password.attrib["y"]) > float(nick.attrib["y"]) + float(nick.attrib["height"])
for field in ("nick_border", "password_border"):
    assert len(login.find(field).findall("auto_frameline")) == 4
authorize, registration = login.find("authorize"), login.find("registration")
field_center = float(nick.attrib["x"]) + float(nick.attrib["width"]) / 2
assert abs(float(authorize.attrib["x"]) + float(authorize.attrib["width"]) / 2 - field_center) < 0.00001
assert not any(child.tag.startswith("texture") for child in registration)
assert registration.find("text").attrib["align"] == "r"
assert registration.attrib["y"] == login.find("remember_password_label").attrib["y"]
assert login.find("remember_password").attrib["x"] == nick.attrib["x"]
assert float(login.find("auto_login_label").attrib["y"]) > float(authorize.attrib["y"]) + float(authorize.attrib["height"])
assert float(login.find("result").attrib["y"]) > float(login.find("auto_login_label").attrib["y"]) + float(login.find("auto_login_label").attrib["height"])
assert float(login.find("result").attrib["y"]) + float(login.find("result").attrib["height"]) <= float(login.attrib["height"])
assert authorize.find("text").attrib["y"] == "2"
assert authorize.attrib["width"] == "180"
assert float(login.find("nick_box").attrib["y"]) - float(login.find("hint").attrib["y"]) == 18
assert float(login.find("remember_password_label").attrib["y"]) - (float(password.attrib["y"]) + float(password.attrib["height"])) == 5
assert float(login.find("remember_password_label_hitbox").attrib["x"]) + float(login.find("remember_password_label_hitbox").attrib["width"]) < float(registration.attrib["x"])
for name in ("auto_login", "remember_password"):
    hitbox = login.find(name + "_label_hitbox")
    assert hitbox.attrib["y"] == login.find(name + "_label").attrib["y"]
    assert not list(hitbox), "caption hitbox must not draw a duplicate label/texture"
textures = ET.parse(root / "gamedata/configs/ui/textures_descr/ui_pf_irc_controls.xml").getroot()
for suffix in ("e", "h", "t", "d"):
    sprite = textures.find(f".//texture[@id='ui_pf_irc_login_authorize_{suffix}']")
    assert sprite.attrib["width"] == "240" and sprite.attrib["height"] == "32"
    assert sprite.attrib["y"] == "256", "wider sign-in must have its own new atlas row"
assert abs(float(registration.attrib["x"]) + float(registration.attrib["width"]) - 305) < 0.00001
assert float(login.find("password_eye").attrib["x"]) > float(login.find("password_hitbox").attrib["x"]) + float(login.find("password_hitbox").attrib["width"])
assert layout.find("language_ru").attrib["y"] == layout.find("settings_button").attrib["y"]
assert not layout.findall(".//*[@hint]"), "Native fixed-language hints escaped the IRC localization layer"
source = (root / "gamedata/scripts/pf_irc_chat_pda.script").read_text(encoding="utf-8")
for path in re.findall(r'xml:Init\w+\("([a-z0-9_:]+)"[,)]', source):
    assert layout.find(path.replace(":", "/")) is not None, "Missing native UI node: " + path
for language in ("rus", "eng"):
    strings = ET.parse(root / f"gamedata/configs/text/{language}/st_pf_irc_auth.xml").getroot()
    assert len(strings.findall("string")) == 20
    binary = (root / f"gamedata/configs/text/{language}/st_pf_irc_auth.xml").read_bytes()
    assert binary.decode("cp1251").encode("cp1251") == binary
data = (root / "gamedata/scripts/pf_irc_localization_data.script").read_text(encoding="utf-8")
assert "irc_hint" in (root / "tools/update_pf_irc_localization.py").read_text(encoding="utf-8")
assert '"pf_irc_password_optional"' in data and '"pf_irc_remember_password_hint"' in data
print("PASS auth XML: aligned fields, remember/link row, centered sign-in, auto-login below, bounded errors, 8 border edges, inset eye, all native paths, RU/EN CP1251 tables")
