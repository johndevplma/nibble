#!/usr/bin/env python3
"""Generates the named colors in Resources/Assets.xcassets (light, dark, and Increase
Contrast variants). Edit the table and rerun; the catalog is committed."""
import json, os

# name: (light, dark, light high-contrast, dark high-contrast)
COLORS = {
    # Paper surfaces: near-neutral paper in light mode, neutral #191919 in dark mode.
    "Paper":        ("#FAFAF9", "#191919", "#FFFFFF", "#111111"),
    "PaperList":    ("#F3F3F1", "#1E1E1E", "#F3F3F1", "#161616"),
    # Neutral text: near-black / near-white; secondary (checked items, numbers) neutral grey.
    "Ink":          ("#111111", "#F2F2F2", "#000000", "#FFFFFF"),
    "InkSecondary": ("#6E6E6E", "#9A9A9A", "#4A4A4A", "#C8C8C8"),
    # Marks drawn on an accent fill (check marks, prominent button labels).
    "OnAccent":     ("#FFFFFF", "#191919", "#FFFFFF", "#000000"),
    # Workspace accents (WorkspaceAccent.assetName). Each clears 4.3:1 on Paper in both modes.
    "AccentEmber":    ("#C4521A", "#F08C52", "#A3410F", "#FFA673"),
    "AccentBlue":     ("#2C5DB0", "#86AAF2", "#1F4A94", "#A6C2FF"),
    "AccentForest":   ("#2C7A4E", "#6DC290", "#1D6139", "#8EDCAD"),
    "AccentPlum":     ("#7C479C", "#C79AE6", "#663384", "#DBB6F5"),
    "AccentGraphite": ("#53575D", "#AEB3BA", "#3B3E43", "#CDD1D6"),
    "AccentRose":     ("#B53A61", "#F08BAA", "#962A4D", "#FFA9C2"),
    "AccentTeal":     ("#1C777C", "#5EC6CA", "#125F63", "#82DDE0"),
    "AccentOchre":    ("#93660E", "#E2B04E", "#79520A", "#F2C670"),
    "AccentMidnight": ("#1E3A78", "#6F8EE6", "#142A5C", "#8FA8F0"),
}

def comp(h):
    h = h.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return {"color-space": "srgb", "components": {"red": f"0x{r:02X}", "green": f"0x{g:02X}", "blue": f"0x{b:02X}", "alpha": "1.000"}}

root = os.path.join(os.path.dirname(__file__), "..", "Resources", "Assets.xcassets")
os.makedirs(root, exist_ok=True)
info = {"info": {"author": "xcode", "version": 1}}
with open(os.path.join(root, "Contents.json"), "w") as f: json.dump(info, f, indent=2)
for name, (light, dark, lhc, dhc) in COLORS.items():
    d = os.path.join(root, f"{name}.colorset"); os.makedirs(d, exist_ok=True)
    dark_a = {"appearance": "luminosity", "value": "dark"}
    hc = {"appearance": "contrast", "value": "high"}
    colors = [
        {"idiom": "universal", "color": comp(light)},
        {"idiom": "universal", "appearances": [dark_a], "color": comp(dark)},
        {"idiom": "universal", "appearances": [hc], "color": comp(lhc)},
        {"idiom": "universal", "appearances": [dark_a, hc], "color": comp(dhc)},
    ]
    with open(os.path.join(d, "Contents.json"), "w") as f: json.dump({"colors": colors, **info}, f, indent=2)
print("wrote", len(COLORS), "colors")
