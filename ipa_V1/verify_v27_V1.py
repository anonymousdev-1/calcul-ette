#!/usr/bin/env python3
"""Vérification V1 de l'IPA V27 : refonte moderne + connexion native V22.

Les noms de méthodes privées et les clés de dictionnaire peuvent être
optimisés hors du binaire : les contrôles portent sur des littéraux conservés
et sur les noms de classes enregistrés par le runtime Objective-C.
"""
import os
import plistlib
import sys
import zipfile

IPA = "/home/martin/unusable_app_V27/ipa_V1/unusable_app_V27.ipa"
SOURCE_DIR = "/home/martin/unusable_app_V27/unusable_app"
APP = "Payload/unusable_app.app/"

with zipfile.ZipFile(IPA) as z:
    names = z.namelist()
    info = plistlib.loads(z.read(APP + "Info.plist"))
    storyboard_info = plistlib.loads(
        z.read(APP + "Base.lproj/Main.storyboardc/Info.plist")
    )
    binary = z.read(APP + "unusable_app")

manifest = info.get("UIApplicationSceneManifest", {})
scene_configs = manifest.get("UISceneConfigurations", {}).get(
    "UIWindowSceneSessionRoleApplication", []
)
scene_storyboard = (
    scene_configs[0].get("UISceneStoryboardFile") if scene_configs else None
)

checks = []
checks.append(("bundle id", info.get("CFBundleIdentifier") == "com.anonymous.unusable_app", info.get("CFBundleIdentifier")))
checks.append(("nom affiché", info.get("CFBundleDisplayName") == "unusable_app", info.get("CFBundleDisplayName")))
checks.append(("nom binaire", info.get("CFBundleExecutable") == "unusable_app", info.get("CFBundleExecutable")))
checks.append(("storyboard principal", info.get("UIMainStoryboardFile") == "Main", info.get("UIMainStoryboardFile")))
checks.append(("storyboard scène", scene_storyboard == "Main", scene_storyboard))
checks.append(("launch screen", info.get("UILaunchStoryboardName") == "LaunchScreen", info.get("UILaunchStoryboardName")))
checks.append(("binaire présent", APP + "unusable_app" in names, None))
checks.append(("Main.storyboardc compilé", APP + "Base.lproj/Main.storyboardc/Info.plist" in names, None))
checks.append(("LaunchScreen.storyboardc compilé", APP + "Base.lproj/LaunchScreen.storyboardc/Info.plist" in names, None))
checks.append(("Assets.car", APP + "Assets.car" in names, None))
checks.append(("entrée storyboard d'origine", storyboard_info.get("UIStoryboardDesignatedEntryPointIdentifier") == "UIViewController-i9v-RA-ckO", storyboard_info.get("UIStoryboardDesignatedEntryPointIdentifier")))
checks.append(("pas de root factice V8", not any("Rt9-Xp-2kL" in n for n in names), None))

# Refonte V23 : classes compilées
for name in ["ModernSearchViewController", "ProfileDetailViewController",
             "NativeVideoDetailViewController", "AccountTabsViewController",
             "ModernAPIService", "HtmlParserService", "ThemeManager",
             "ModernVideoCollectionViewCell", "ProfileCollectionViewCell"]:
    checks.append((f"classe {name} compilée", name.encode() in binary, None))

# Endpoints et sélecteurs réellement vérifiés sous VPN
for literal in [b"webmasters/search", b"webmasters/video_by_id", b"webmasters/categories",
                b"webmasters/stars_detailed", b"pornstars/search", b"channels/search",
                b"performerCard", b"/videos/favorites?page=", b"/videos/recent?page=", b"playlistWrapperUpdated",
                b"accountUsername", b"modernThemeMode", b"Rechercher vid", b"os enregistr", b"Populaire dans votre pays", b"TrendingSection", b"SearchSuggestions", b"autocompleteToken", b"Enregistre localement", b"Partage la vid", b"systemGroupedBackground", b"preferredFont"]:
    checks.append((f"littéral {literal.decode()} compilé", literal in binary, None))

# Connexion native V22 conservée
for literal in [b"PlaylistsViewController", b"NativeLoginViewController",
                b"front/authenticate", b"Connexion via le site",
                b"pc_login_modal_%3Ahomepage_redesign", b"accountLoggedIn", b"isSessionOnly"]:
    checks.append((f"V22 {literal.decode()} compilé", literal in binary, None))

nib_names = [n for n in names if n.endswith(".nib") or ".nib/" in n]
checks.append(("nibs présents", len(nib_names) >= 10, len(nib_names)))

suspicious = []
for needle in ("ICO-Visualizer", "ICO_visualizer", "ICOVisualizer", "AnonsDeveloper"):
    for n in names:
        if needle.lower() in n.lower():
            suspicious.append((needle, n))
checks.append(("aucune identité historique", not suspicious, suspicious[:5]))

# Sécurité : aucun mot de passe écrit dans UserDefaults
leaks = []
for root, _, files in os.walk(SOURCE_DIR):
    for filename in files:
        if not filename.endswith(".swift"):
            continue
        path = os.path.join(root, filename)
        for line in open(path, encoding="utf-8", errors="ignore").read().splitlines():
            if line.strip().startswith("//"):
                continue
            if "password" in line.lower() and "userdefaults" in line.lower():
                leaks.append(os.path.relpath(path, SOURCE_DIR))
checks.append(("aucun stockage du mot de passe", not leaks, leaks[:3]))

failed = 0
for label, ok, value in checks:
    print(f"{'OK  ' if ok else 'FAIL'} {label}" + (f" : {value}" if value is not None and not ok else ""))
    if not ok:
        failed += 1

print(f"\n{len(checks) - failed}/{len(checks)} contrôles réussis — {len(names)} entrées dans l'IPA")
sys.exit(1 if failed else 0)
