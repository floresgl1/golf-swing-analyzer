"""Apply RangeRep's label and permissions after flutter create."""
from pathlib import Path
import xml.etree.ElementTree as ET

ANDROID = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", ANDROID)


def configure(path):
    tree = ET.parse(path, parser=ET.XMLParser(target=ET.TreeBuilder(insert_comments=True)))
    root = tree.getroot()
    app = root.find("application")
    if app is None:
        raise ValueError("Missing Android application")
    app.set(f"{{{ANDROID}}}label", "RangeRep")
    name = f"{{{ANDROID}}}name"
    for permission in ("android.permission.CAMERA", "android.permission.INTERNET"):
        if not any(node.get(name) == permission for node in root.findall("uses-permission")):
            root.insert(0, ET.Element("uses-permission", {name: permission}))
    ET.indent(tree)
    tree.write(path, encoding="utf-8")


if __name__ == "__main__":
    configure(Path(__file__).resolve().parents[1] / "android/app/src/main/AndroidManifest.xml")
