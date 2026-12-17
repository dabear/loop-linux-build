#!/usr/bin/env python3
"""Profiles, entitlements and signature checks for Loop's device build; sign-loop.sh runs it (docs/SIGNING-DESIGN.md).

  loop-signing.py plan APP SIGNING_DIR LOOP_DIR OUT   match each bundle in APP to its profile, check every entitlement
                                                      it asks for against that profile, write OUT/plan.tsv, the
                                                      entitlements to sign, OUT/cert.der and OUT/summary.md (what
                                                      was checked: no key, no password). Signs nothing.
  loop-signing.py verify APP OUT                      read the signatures back from the signed APP and compare them
                                                      with OUT/plan.tsv: identifier, team, entitlements, certificate,
                                                      embedded profile; nested frameworks and dylibs signed

Environment: TEAM_ID, MAIN_APP_BUNDLE_IDENTIFIER, LOOP_ENTITLEMENTS (the app's file in LOOP_DIR, default
Loop/Loop.entitlements, as Loop.xcconfig). The app's bundle id is MAIN_APP_BUNDLE_IDENTIFIER + ".Loop" when it is set
in an xcconfig file, as in LoopKit's browser build (Loop's project adds "$(inherited).Loop"), or exactly
MAIN_APP_BUNDLE_IDENTIFIER when it was given on the build's command line; both are accepted, and the app's id is the
base of the others. Development and distribution (Ad Hoc, App Store) profiles and certificates are accepted alike; a
certificate whose name says which kind it is must fit the profiles' kind.
openssl reads the p12 password from SIGNING_DIR/cert.password itself
(-passin file:); it is never an argument and nothing here prints it. Exit 1 with every problem found, each on a line
starting "error:".
"""
import base64
import datetime
import os
import plistlib
import re
import struct
import subprocess
import sys
import tempfile

# Loop's targets by bundle id (after MAIN_APP_BUNDLE_IDENTIFIER) and their CODE_SIGN_ENTITLEMENTS in the Loop project
# (Loop.xcodeproj/project.pbxproj, LoopWorkspace dev and main). None: no entitlements file. The app's: LOOP_ENTITLEMENTS.
TARGETS = {
    "": ("Loop", "LOOP_ENTITLEMENTS"),
    ".Loop-Intent-Extension": ("Loop Intent Extension", "Loop Intent Extension/Loop Intent Extension.entitlements"),
    ".LoopWidgetExtension": ("Loop Widget Extension", "Loop Widget Extension/Bootstrap/LoopWidgetExtension.entitlements"),
    ".statuswidget": ("Loop Status Extension", "Loop Status Extension/Loop Status Extension.entitlements"),
    ".LoopWatch": ("WatchApp", None),
    ".LoopWatch.watchkitextension": ("WatchApp Extension", "WatchApp Extension/WatchApp Extension.entitlements"),
}
errors = []


def error(msg):
    errors.append(msg)
    print(f"error: {msg}", file=sys.stderr)


def finish():
    if errors:
        print(f"error: {len(errors)} problem(s); nothing was signed" if sys.argv[1] == "plan"
              else f"error: {len(errors)} problem(s) in the signed app", file=sys.stderr)
        sys.exit(1)


def load_plist(path):
    with open(path, "rb") as f:
        return plistlib.load(f)


def bundles(app):
    """The app, its PlugIns/*.appex, Watch/*.app and their PlugIns/*.appex"""
    def sub(d, ext):
        p = os.path.join(d, "PlugIns" if ext == ".appex" else "Watch")
        return sorted(os.path.join(p, n) for n in os.listdir(p) if n.endswith(ext)) if os.path.isdir(p) else []
    out = [app] + sub(app, ".appex")
    for w in sub(app, ".app"):
        out += [w] + sub(w, ".appex")
    return out


# --- profiles --------------------------------------------------------------------------------------------------------

class Profile:
    def __init__(self, path):
        raw = open(path, "rb").read()
        start, end = raw.find(b"<?xml"), raw.rfind(b"</plist>")
        if start < 0 or end < start:
            raise ValueError("no plist inside (not a provisioning profile)")
        p = plistlib.loads(raw[start:end + len(b"</plist>")])
        self.path, self.raw = path, raw
        self.name = p.get("Name", os.path.basename(path))
        self.uuid = p.get("UUID", "?")
        self.team = (p.get("TeamIdentifier") or [""])[0]
        self.ent = p.get("Entitlements") or {}
        self.appid = self.ent.get("application-identifier", "")
        prefix = (p.get("ApplicationIdentifierPrefix") or [self.appid.split(".", 1)[0]])[0]
        self.prefix = prefix
        self.pattern = self.appid[len(prefix) + 1:] if self.appid.startswith(prefix + ".") else self.appid.split(".", 1)[-1]
        self.expires = p.get("ExpirationDate")
        self.certs = p.get("DeveloperCertificates") or []
        if p.get("ProvisionsAllDevices"):
            self.kind = "Enterprise"
        elif p.get("ProvisionedDevices"):
            self.kind = "Development" if self.ent.get("get-task-allow") else "Ad Hoc"
        else:
            self.kind = "App Store"

    def matches(self, ident):
        return self.pattern == ident or (self.pattern.endswith("*") and ident.startswith(self.pattern[:-1]))

    def expired(self):
        now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)   # plistlib's dates: naive UTC
        return self.expires is not None and self.expires.replace(tzinfo=None) < now

    def label(self):
        return f'"{self.name}" ({os.path.basename(self.path)})'


class Certificate:
    """The certificate in cert.p12 (never its key): DER, common name, end date, kind. openssl reads the password file
    itself."""

    def __init__(self, signing_dir):
        p12, pw = os.path.join(signing_dir, "cert.p12"), "file:" + os.path.join(signing_dir, "cert.password")
        why = ""
        for extra in ([], ["-legacy"]):   # OpenSSL 3 needs -legacy for a p12 with old algorithms (RC2, older Macs)
            r = subprocess.run(["openssl", "pkcs12", *extra, "-in", p12, "-passin", pw, "-nokeys", "-clcerts"],
                               stdin=subprocess.DEVNULL, capture_output=True)
            m = re.search(rb"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", r.stdout, re.S)
            if r.returncode == 0 and m:
                break
            why = why or (r.stderr.decode(errors="replace").strip().splitlines() or ["no certificate in it"])[0]
        else:
            raise ValueError(f"cannot open cert.p12 with the password in cert.password (openssl: {why})")
        pem = m.group(0)
        self.der = base64.b64decode(b"".join(m.group(1).split()))

        def x509(*args):
            return subprocess.run(["openssl", "x509", "-noout", *args], input=pem, capture_output=True)
        s = x509("-subject", "-enddate").stdout.decode(errors="replace")
        self.info = s.strip().replace("\n", ", ")
        cn = re.search(r"commonName\s*=\s*(.*)", x509("-subject", "-nameopt", "multiline,utf8,-esc_msb").stdout
                       .decode(errors="replace"))
        self.cn = cn.group(1).strip() if cn else "?"
        end = re.search(r"notAfter=(.*)", s)
        self.enddate = end.group(1).strip() if end else "?"
        self.expired = x509("-checkend", "0").returncode != 0
        # Apple's certificate names say their kind: "Apple Development: …" / "iPhone Developer: …" sign Development
        # profiles, "Apple Distribution: …" / "iPhone Distribution: …" Ad Hoc, App Store and Enterprise ones
        if re.match(r"(Apple Development|iPhone Developer)\b", self.cn):
            self.kind = "development"
        elif re.match(r"(Apple Distribution|iPhone Distribution)\b", self.cn):
            self.kind = "distribution"
        else:
            self.kind = None

    def fits(self, profile_kind):
        """Whether this certificate's kind can sign with a profile of PROFILE_KIND (unknown kind: not checked)"""
        if self.kind is None:
            return True
        return (profile_kind == "Development") == (self.kind == "development")


# --- entitlements ----------------------------------------------------------------------------------------------------

def expand(v, values):
    """$(NAME) / ${NAME} build settings in entitlement values; an unknown one is an error (KeyError)"""
    if isinstance(v, str):
        return re.sub(r"\$[({]([A-Za-z0-9_]+)[)}]", lambda m: values[m.group(1)], v)
    if isinstance(v, list):
        return [expand(x, values) for x in v]
    if isinstance(v, dict):
        return {k: expand(x, values) for k, x in v.items()}
    return v


def str_ok(req, granted):
    return req == granted or granted == "*" or (granted.endswith("*") and req.startswith(granted[:-1]))


def allowed(req, granted):
    """Whether the profile's value GRANTED allows the requested value REQ (as Xcode checks it)"""
    if isinstance(req, bool):
        return granted is True or not req
    if isinstance(req, str):
        if isinstance(granted, str):
            return str_ok(req, granted)
        return isinstance(granted, list) and any(isinstance(g, str) and str_ok(req, g) for g in granted)
    if isinstance(req, list):
        if isinstance(granted, (str, list)):
            return all(allowed(x, granted) for x in req)
        return False
    return req == granted


def show(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, list):
        return "[" + ", ".join(show(x) for x in v) + "]"
    return str(v)


def write_summary(path, cert, team, rows, kinds):
    """What was checked, as Markdown for the run's summary: names, ids and dates only, no key and no password"""
    def cell(v):
        return str(v).replace("|", "\\|").replace("\n", " ")
    lines = [
        f"Certificate: `{cell(cert.cn)}` ({cert.kind or 'kind not named'}), valid until {cell(cert.enddate)}; "
        f"team `{cell(team)}`. Its private key and password are not shown.",
        "",
        "| Target | Bundle ID | Profile | Kind | Expires | Entitlements checked against the profile |",
        "|---|---|---|---|---|---|",
    ]
    lines += [f"| {' | '.join(cell(v) for v in r)} |" for r in sorted(rows, key=lambda r: r[1])]
    lines.append("")
    lines.append("Checked before signing, for every bundle: the profile is for this team and this bundle ID, lists the "
                 "certificate, has not expired, and allows every entitlement Loop's entitlements file asks for. After "
                 "signing: each signature read back (identifier, team, certificate, entitlements, embedded profile).")
    if "App Store" in kinds:
        lines.append("")
        lines.append("App Store profiles: such a Loop.ipa installs only through TestFlight or the App Store, not "
                     "directly on a phone.")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")


# --- plan ------------------------------------------------------------------------------------------------------------

def plan(app, signing_dir, loop_dir, out):
    team, main = os.environ.get("TEAM_ID", ""), os.environ.get("MAIN_APP_BUNDLE_IDENTIFIER", "")
    if not team or not main:
        error("TEAM_ID and MAIN_APP_BUNDLE_IDENTIFIER must be set")
        finish()
    app = app.rstrip("/")
    try:
        c = Certificate(signing_dir)
        cert = c.der
        print(f"   certificate: {c.info} ({c.kind or 'kind not named by its common name: not checked against the profiles'})")
        if c.expired:
            error("the certificate in cert.p12 has expired")
    except ValueError as e:
        error(str(e))
        finish()
    profiles = []
    pdir = os.path.join(signing_dir, "profiles")
    for n in sorted(os.listdir(pdir)):
        if n.endswith(".mobileprovision"):
            try:
                profiles.append(Profile(os.path.join(pdir, n)))
            except (ValueError, plistlib.InvalidFileException) as e:
                error(f"profiles/{n}: {e}")
    rows, used, kinds, summary = [], set(), set(), []
    base = main   # the app's own bundle id: main, or main + ".Loop" (see the top of this file)
    for b in bundles(app):
        rel = os.path.relpath(b, os.path.dirname(app))
        try:
            ident = load_plist(os.path.join(b, "Info.plist"))["CFBundleIdentifier"]
        except (OSError, KeyError, plistlib.InvalidFileException) as e:
            error(f"{rel}: no CFBundleIdentifier in its Info.plist ({e})")
            continue
        if b == app and ident == main + ".Loop":
            base = ident
            print(f"   bundle ids: {base}, as LoopKit's browser build (MAIN_APP_BUNDLE_IDENTIFIER {main} + Loop's "
                  f"\".Loop\"); app group group.{base}Group")
        if ident != base and not ident.startswith(base + "."):
            error(f"{rel}: bundle id {ident} does not start with MAIN_APP_BUNDLE_IDENTIFIER {base} (was the app built "
                  f"with another MAIN_APP_BUNDLE_IDENTIFIER?)")
            continue
        if ident[len(base):] not in TARGETS:
            error(f"{rel}: bundle id {ident} is not one of Loop's known targets; add its entitlements file to TARGETS "
                  f"in tools/loop-signing.py")
            continue
        target, ent_file = TARGETS[ident[len(base):]]
        who = f"{target} ({ident})"
        if ent_file == "LOOP_ENTITLEMENTS":
            ent_file = os.environ.get("LOOP_ENTITLEMENTS") or "Loop/Loop.entitlements"
        # the profile: exact bundle id before a wildcard; in the team, listing the certificate, not expired first
        cands = [p for p in profiles if p.matches(ident)]
        if not cands:
            have = ", ".join(f"{p.label()} for {p.appid or '?'}" for p in profiles) or "none"
            error(f"{who}: no profile in {pdir} is for this bundle id (profiles: {have})")
            if b == app and base == main and any(p.matches(main + ".Loop") for p in profiles):
                error(f"the profiles are for {main}.Loop, as in LoopKit's browser build, but the app was built as "
                      f"{main}: set MAIN_APP_BUNDLE_IDENTIFIER in an xcconfig file (build-loop.sh does), not on the "
                      f"build's command line, where it replaces Loop's \"$(inherited).Loop\"")
            continue
        cands.sort(key=lambda p: (p.team == team, cert in p.certs, not p.expired(), p.pattern == ident,
                                  len(p.pattern)), reverse=True)
        p = cands[0]
        used.add(p.path)
        bad = len(errors)
        if p.team != team:
            error(f"{who}: profile {p.label()} is for team {p.team or '?'}, but TEAM_ID is {team}")
        if cert not in p.certs:
            error(f"{who}: profile {p.label()} does not list the certificate in cert.p12; download the profile again "
                  f"after adding that certificate to it in Apple Developer")
        if p.expired():
            error(f"{who}: profile {p.label()} expired on {p.expires:%Y-%m-%d}")
        if not c.fits(p.kind):
            need = "Apple Development" if p.kind == "Development" else "Apple Distribution"
            error(f"{who}: profile {p.label()} is of kind {p.kind}, but cert.p12 holds a {c.kind} certificate "
                  f"({c.cn}); {p.kind} profiles are signed with an {need} certificate")
        requested = {}
        if ent_file:
            path = os.path.join(loop_dir, ent_file)
            try:
                requested = load_plist(path)
            except (OSError, plistlib.InvalidFileException) as e:
                error(f"{who}: cannot read its entitlements file {path}: {e}")
                continue
        values = {"APP_GROUP_IDENTIFIER": f"group.{base}Group", "MAIN_APP_BUNDLE_IDENTIFIER": base,
                  "PRODUCT_BUNDLE_IDENTIFIER": ident, "TeamIdentifierPrefix": team + ".",
                  "AppIdentifierPrefix": p.prefix + ".", "DEVELOPMENT_TEAM": team, "LOOP_DEVELOPMENT_TEAM": team}
        try:
            requested = expand(requested, values)
        except KeyError as e:
            error(f"{who}: {ent_file} uses the build setting $({e.args[0]}), which this script does not know")
            continue
        for k in sorted(requested):
            if k not in p.ent:
                error(f"{who}: entitlement {k} (requested by {ent_file}) is not in profile {p.label()}; enable that "
                      f"capability for {ident} in Apple Developer and download the profile again")
            elif k != "aps-environment" and not allowed(requested[k], p.ent[k]):
                error(f"{who}: entitlement {k} = {show(requested[k])} (requested by {ent_file}) is not allowed by "
                      f"profile {p.label()}, which grants {show(p.ent[k])}")
        if len(errors) > bad:
            continue
        signed = dict(requested)
        if "aps-environment" in signed:   # as Xcode signs: the profile's environment
            signed["aps-environment"] = p.ent["aps-environment"]
        signed["application-identifier"] = f"{p.prefix}.{ident}"
        signed["com.apple.developer.team-identifier"] = team
        signed["get-task-allow"] = bool(p.ent.get("get-task-allow", False))
        if "beta-reports-active" in p.ent:
            signed["beta-reports-active"] = p.ent["beta-reports-active"]
        n = len(rows)
        ent_out = os.path.join(out, f"{n}.entitlements")
        with open(ent_out, "wb") as f:
            plistlib.dump(signed, f, sort_keys=True)
        rows.append((rel, p.path, ent_out, ident, target))
        kinds.add(p.kind)
        exp = f"{p.expires:%Y-%m-%d}" if p.expires else "?"
        checked = ", ".join(sorted(requested)) or "(none beyond the identifiers)"
        print(f"   {who}: profile {p.label()}, {p.kind}, team {p.team}, expires {exp}")
        print(f"      entitlements: {checked}")
        summary.append((target, ident, p.name, p.kind, exp, checked))
    for p in profiles:
        if p.path not in used:
            print(f"   (not used: {p.label()} for {p.appid or '?'})")
    finish()
    if "App Store" in kinds:
        print("!! An App Store profile: this .ipa installs only through TestFlight or the App Store, not directly on a"
              " phone. For your own iPhone use Development or Ad Hoc profiles that list its UDID.")
    if len(kinds) > 1:
        print(f"!! The profiles are of different kinds ({', '.join(sorted(kinds))}); usually all are the same kind.")
    with open(os.path.join(out, "cert.der"), "wb") as f:
        f.write(cert)
    write_summary(os.path.join(out, "summary.md"), c, team, summary, kinds)
    # inside-out: deeper bundles first (extensions of the watch app, the watch app, the app's extensions, the app)
    rows.sort(key=lambda r: r[0].count(os.sep), reverse=True)
    with open(os.path.join(out, "plan.tsv"), "w") as f:
        for r in rows:
            f.write("\t".join(r) + "\n")


# --- reading signatures back -----------------------------------------------------------------------------------------

def macho_signatures(path):
    """Each slice's code signature as {identifier, team, entitlements (dict or None), cms (bytes)}; None if unsigned"""
    data = open(path, "rb").read()
    slices = [(0, len(data))]
    (magic,) = struct.unpack(">I", data[:4])
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        (n,) = struct.unpack(">I", data[4:8])
        slices = []
        for i in range(n):
            if magic == 0xCAFEBABE:
                _, _, off, size, _ = struct.unpack(">IIIII", data[8 + 20 * i:28 + 20 * i])
            else:
                _, _, off, size, _, _ = struct.unpack(">IIQQII", data[8 + 32 * i:40 + 32 * i])
            slices.append((off, size))
    out = []
    for off, _ in slices:
        (m,) = struct.unpack("<I", data[off:off + 4])
        if m not in (0xFEEDFACF, 0xFEEDFACE):
            raise ValueError("not a Mach-O file")
        (ncmds,) = struct.unpack("<I", data[off + 16:off + 20])
        p, sig = off + (32 if m == 0xFEEDFACF else 28), None
        for _ in range(ncmds):
            cmd, size = struct.unpack("<II", data[p:p + 8])
            if cmd == 0x1D:   # LC_CODE_SIGNATURE
                doff, dsize = struct.unpack("<II", data[p + 8:p + 16])
                sig = data[off + doff:off + doff + dsize]
            p += size
        if sig is None:
            out.append(None)
            continue
        smagic, _, count = struct.unpack(">III", sig[:12])
        if smagic != 0xFADE0CC0:
            raise ValueError("bad code signature")
        s = {"identifier": None, "team": None, "entitlements": None, "cms": b""}
        for i in range(count):
            typ, o = struct.unpack(">II", sig[12 + 8 * i:20 + 8 * i])
            bmagic, blen = struct.unpack(">II", sig[o:o + 8])
            blob = sig[o:o + blen]
            if typ == 0 and bmagic == 0xFADE0C02:   # the code directory
                version, _, _, ident_off = struct.unpack(">IIII", blob[8:24])
                s["identifier"] = blob[ident_off:blob.index(b"\0", ident_off)].decode()
                if version >= 0x20200:
                    (team_off,) = struct.unpack(">I", blob[48:52])
                    if team_off:
                        s["team"] = blob[team_off:blob.index(b"\0", team_off)].decode()
            elif typ == 5 and bmagic == 0xFADE7171:   # entitlements (XML)
                s["entitlements"] = plistlib.loads(blob[8:])
            elif typ == 0x10000:   # the CMS signature; empty when signed ad hoc
                s["cms"] = blob[8:]
        out.append(s)
    return out


def cms_certificates(cms):
    with tempfile.NamedTemporaryFile() as f:
        f.write(cms)
        f.flush()
        r = subprocess.run(["openssl", "pkcs7", "-inform", "DER", "-in", f.name, "-print_certs"], capture_output=True)
    return [base64.b64decode(b"".join(m.split()))
            for m in re.findall(rb"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", r.stdout, re.S)]


def check_code(path, what, team, cert, ident=None):
    """Errors for one Mach-O's signature; returns the first slice's signature"""
    try:
        sigs = macho_signatures(path)
    except (OSError, ValueError, struct.error) as e:
        error(f"{what}: cannot read {path}: {e}")
        return None
    for s in sigs:
        if s is None:
            error(f"{what}: not signed")
            return None
        if ident and s["identifier"] != ident:
            error(f"{what}: signed as {s['identifier']}, not {ident}")
        if not s["cms"]:
            error(f"{what}: signed ad hoc (no certificate)")
        elif cert not in cms_certificates(s["cms"]):
            error(f"{what}: the signature does not carry the certificate from cert.p12")
        if s["team"] != team:
            error(f"{what}: team in the signature is {s['team'] or 'none'}, not {team}")
    rcodesign = os.environ.get("RCODESIGN")
    if rcodesign:   # rcodesign's own check too: the code directory hashes and the CMS signature
        r = subprocess.run([rcodesign, "verify", path], stdin=subprocess.DEVNULL, capture_output=True)
        if r.returncode != 0:
            tail = (r.stdout + r.stderr).decode(errors="replace").strip().splitlines()[-3:]
            error(f"{what}: rcodesign verify failed: {' / '.join(tail)}")
    return sigs[0]


def verify(app, out):
    team = os.environ.get("TEAM_ID", "")
    app = app.rstrip("/")
    cert = open(os.path.join(out, "cert.der"), "rb").read()
    rows = [line.rstrip("\n").split("\t") for line in open(os.path.join(out, "plan.tsv"))]
    top = os.path.dirname(app)
    for rel, prof_path, ent_path, ident, target in reversed(rows):
        b = os.path.join(top, rel)
        print(f"== {rel} ({target}, {ident})")
        exe = load_plist(os.path.join(b, "Info.plist")).get("CFBundleExecutable", "")
        s = check_code(os.path.join(b, exe), target, team, cert, ident)
        want = load_plist(ent_path)
        if s:
            print(f"   signature: identifier {s['identifier']}, team {s['team'] or 'none'}, "
                  f"{'certificate signature' if s['cms'] else 'ad hoc'}")
            if s["entitlements"] != want:
                error(f"{target}: the entitlements in the signature differ from the planned ones ({ent_path})")
            print("   entitlements in the signature:" + ("" if s["entitlements"] else " none"))
            for k, v in sorted((s["entitlements"] or {}).items()):
                print(f"     {k} = {show(v)}")
        try:
            embedded = open(os.path.join(b, "embedded.mobileprovision"), "rb").read()
        except OSError:
            error(f"{target}: no embedded.mobileprovision")
            continue
        p = Profile(prof_path)
        if embedded != p.raw:
            error(f"{target}: embedded.mobileprovision is not the planned profile {p.label()}")
        exp = f"{p.expires:%Y-%m-%d}" if p.expires else "?"
        print(f"   embedded profile: {p.label()} {p.uuid}, {p.kind}, team {p.team}, expires {exp}")
    nested = 0
    for d, dirs, files in os.walk(app):
        for n in sorted(dirs):
            if n.endswith(".framework"):
                fw = os.path.join(d, n)
                info = os.path.join(fw, "Info.plist")
                exe = load_plist(info).get("CFBundleExecutable", n[:-10]) if os.path.isfile(info) else n[:-10]
                check_code(os.path.join(fw, exe), os.path.relpath(fw, top), team, cert)
                nested += 1
        for n in sorted(files):
            if n.endswith(".dylib") and ".framework" not in d:
                check_code(os.path.join(d, n), os.path.relpath(os.path.join(d, n), top), team, cert)
                nested += 1
    print(f"== {nested} nested frameworks and libraries checked")
    finish()


if __name__ == "__main__":
    if len(sys.argv) == 6 and sys.argv[1] == "plan":
        plan(*sys.argv[2:])
    elif len(sys.argv) == 4 and sys.argv[1] == "verify":
        verify(*sys.argv[2:])
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(64)
