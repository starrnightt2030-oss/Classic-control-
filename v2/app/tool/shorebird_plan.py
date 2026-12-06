"""Code push (Shorebird) for the Android build: small patches instead of a new APK.

    python tool/shorebird_plan.py stamp N
        -> lib/build_stamp.dart with the build number (a patch must carry its own number,
           and a --dart-define has to stay the same between a release and its patches)

    python tool/shorebird_plan.py plan --repo owner/name --build N --flutter X --out shorebird.json
        -> decides how this build reaches phones, written to $GITHUB_OUTPUT (mode, base,
           release) and to shorebird.json for update.json:
           off     no SHOREBIRD_TOKEN secret or no shorebird.yaml: a plain APK, as before
           release the native side changed (plugins, platform patches, bundled images...),
                   or there is no Shorebird release yet: a new APK, the base for patches
           patch   only Dart code changed since the base release: a small code patch,
                   no new APK (phones on the base APK get it on their next start)
           and adds shorebird.yaml to the pubspec assets when a release or patch is made.

    python tool/shorebird_plan.py off --out shorebird.json
        -> the Shorebird step failed and the build fell back to a plain APK
"""
import argparse
import hashlib
import json
import os
import pathlib
import subprocess
import urllib.request

APP = pathlib.Path(__file__).resolve().parent.parent
ROOT = APP.parent.parent

# tracked files that only change the Dart program (a patch carries them) or never reach it
DART_ONLY = ("v2/app/lib/", "v2/app/test/", "v2/app/README", "v2/app/tool/pack_manifest.py", "v2/app/tool/win_patch.py",
             "v2/app/tool/shorebird_plan.py", "v2/app/tool/quick_tests.txt",
             "v2/app/tool/extra_patch_bases.txt", "v2/app/tool/same_native.txt",
             # the CI web preview (lib/main_lab_preview.dart + its screenshot script) never
             # reaches the apps
             "v2/app/tool/preview/")


def native_hash(flutter: str) -> str:
    """everything a code patch can not change: platform patches, pubspec (plugins),
    bundled images and fonts, the build workflow, the Flutter version"""
    out = subprocess.run(["git", "ls-files", "-s", "--", "v2/app", "v2/packages", ".github/workflows/v2-app.yml"],
                         cwd=ROOT, capture_output=True, text=True, check=True).stdout
    keep = sorted(l for l in out.splitlines() if "\t" in l and not l.split("\t", 1)[1].startswith(DART_ONLY))
    # the version line of the pubspec only names the release
    pub = (APP / "pubspec.yaml").read_text(encoding="utf-8")
    pub = "\n".join(l for l in pub.splitlines() if not l.startswith("version:"))
    h = hashlib.sha256()
    h.update("\n".join(keep).encode())
    h.update(pub.encode())
    h.update(flutter.encode())
    return h.hexdigest()


def latest(repo: str) -> dict:
    try:
        url = f"https://github.com/{repo}/releases/download/v2-app-latest/update.json"
        with urllib.request.urlopen(url, timeout=30) as r:
            return json.loads(r.read().decode("utf-8"))
    except Exception as e:  # first build, or GitHub not answering: make a release
        print("no latest update.json:", e)
        return {}


def output(**kw) -> None:
    gh = os.environ.get("GITHUB_OUTPUT")
    for k, v in kw.items():
        print(f"{k}={v}")
        if gh:
            with open(gh, "a", encoding="utf-8") as f:
                f.write(f"{k}={v}\n")


def add_asset() -> None:
    p = APP / "pubspec.yaml"
    s = p.read_text(encoding="utf-8")
    if "- shorebird.yaml" not in s:
        s = s.replace("  assets:\n", "  assets:\n    - shorebird.yaml\n", 1)
        p.write_text(s, encoding="utf-8")


def plan(a) -> None:
    out = pathlib.Path(a.out)
    if not os.environ.get("SHOREBIRD_TOKEN") or not (APP / "shorebird.yaml").exists():
        out.write_text("{}", encoding="utf-8")
        output(mode="off", base=0, release="")
        return
    version = next(l.split(":", 1)[1].strip().split("+")[0] for l in (APP / "pubspec.yaml").read_text(encoding="utf-8").splitlines() if l.startswith("version:"))
    nat = native_hash(a.flutter)
    last = latest(a.repo)
    sb = last.get("shorebird") or {}
    # tool/same_native.txt: "<base> <hash>" lines — this tree's native side (hash) is known to be
    # the same as that base's, though its stored hash differs (a hashing change, not a native one)
    same = APP / "tool/same_native.txt"
    known = {tuple(l.split()[:2]) for l in same.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")} if same.exists() else set()
    if sb.get("base") and (str(sb["base"]), nat) in known:
        sb["native"] = nat
    if sb.get("native") == nat and sb.get("base") and sb.get("release") and last.get("android"):
        base, rel = int(sb["base"]), sb["release"]
        android = dict(last["android"])
        android.setdefault("tag", f"v2-app-build-{base}")
        info = {"native": nat, "base": base, "release": rel, "patchOf": base, "android": android}
        extra = [l.split() for l in (APP / "tool/extra_patch_bases.txt").read_text(encoding="utf-8").splitlines()
                 if l.strip() and not l.lstrip().startswith("#")] if (APP / "tool/extra_patch_bases.txt").exists() else []
        extra = [(int(b), r) for b, r in extra if int(b) != base]
        if extra:
            info["alsoPatched"] = [b for b, _ in extra]
        output(extra=" ".join(f"{b}:{r}" for b, r in extra))
        mode = "patch"
    else:
        base, rel = a.build, f"{version}+{a.build}"
        info = {"native": nat, "base": base, "release": rel}
        mode = "release"
    add_asset()
    out.write_text(json.dumps(info), encoding="utf-8")
    output(mode=mode, base=base, release=rel)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["stamp", "plan", "off"])
    ap.add_argument("n", nargs="?", type=int, default=0)
    ap.add_argument("--repo", default="")
    ap.add_argument("--build", type=int, default=0)
    ap.add_argument("--flutter", default="")
    ap.add_argument("--out", default="shorebird.json")
    a = ap.parse_args()
    if a.cmd == "stamp":
        (APP / "lib/build_stamp.dart").write_text(
            "// written by tool/shorebird_plan.py stamp\nconst kBuildStamp = %d;\n" % a.n, encoding="utf-8")
        print("build stamp:", a.n)
    elif a.cmd == "plan":
        plan(a)
    else:
        pathlib.Path(a.out).write_text("{}", encoding="utf-8")
        output(mode="off", base=0, release="")


if __name__ == "__main__":
    main()
