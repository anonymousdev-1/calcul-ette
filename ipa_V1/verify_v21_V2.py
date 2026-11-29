#!/usr/bin/env python3
"""Vérification V2 de l'IPA V21 : attends corrigés pour les symboles Swift.

V1 cherchait les noms de méthodes Swift (`persistSessionCookies`,
`hasSessionCookies`) dans le binaire optimisé. Ces noms sont supprimés par
l'éditeur de liens ; les littéraux conservés (`accountLoggedIn`,
`isSessionOnly`) sont utilisés à la place.
"""
import plistlib
import sys
import zipfile

IPA = "/home/martin/unusable_app_V21_ga_V1/ipa_V1/unusable_app_V21.ipa"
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
checks.append(("binaire présent", APP + "unusable_app" in names, APP + "unusable_app" in names))
checks.append(("Main.storyboardc compilé", APP + "Base.lproj/Main.storyboardc/Info.plist" in names, None))
checks.append(("LaunchScreen.storyboardc compilé", APP + "Base.lproj/LaunchScreen.storyboardc/Info.plist" in names, None))
checks.append(("Assets.car", APP + "Assets.car" in names, None))
checks.append(("entrée storyboard d'origine", storyboard_info.get("UIStoryboardDesignatedEntryPointIdentifier") == "UIViewController-i9v-RA-ckO", storyboard_info.get("UIStoryboardDesignatedEntryPointIdentifier")))
checks.append(("pas de root factice V8", not any("Rt9-Xp-2kL" in n for n in names), None))
checks.append(("classe PlaylistsViewController compilée", b"PlaylistsViewController" in binary, None))
checks.append(("classe LoginViewController compilée", b"LoginViewController" in binary, None))
checks.append(("drapeau session local compilé", b"accountLoggedIn" in binary, None))
checks.append(("gestion cookies session compilée", b"isSessionOnly" in binary, None))

nib_names = [n for n in names if n.endswith(".nib") or ".nib/" in n]
checks.append(("nibs présents", len(nib_names) >= 10, len(nib_names)))

suspicious = []
for needle in ("ICO-Visualizer", "ICO_visualizer", "ICOVisualizer", "pornhub", "AnonsDeveloper"):
    for n in names:
        if needle.lower() in n.lower():
            suspicious.append((needle, n))
checks.append(("aucune identité historique", not suspicious, suspicious[:5]))

failed = 0
for label, ok, value in checks:
    print(f"{'OK  ' if ok else 'FAIL'} {label}" + (f" : {value}" if value is not None and not ok else ""))
    if not ok:
        failed += 1

print(f"\n{len(checks) - failed}/{len(checks)} contrôles réussis — {len(names)} entrées dans l'IPA")
sys.exit(1 if failed else 0)
