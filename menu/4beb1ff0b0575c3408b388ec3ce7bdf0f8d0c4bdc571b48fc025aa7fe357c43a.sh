#!/bin/bash
set -euo pipefail
install_ty_oec_menu() {
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin
    [[ "$(id -u)" == 0 ]] || { echo 'Please run with sudo bash.' >&2; return 2; }
    [[ "$(uname -m)" == aarch64 || "$(uname -m)" == arm64 ]] || { echo 'ARM64 OEC required.' >&2; return 2; }
    [[ -x /usr/bin/python3 ]] || { echo 'Install python3 first.' >&2; return 2; }
    [[ -t 1 ]] && : </dev/tty || { echo 'Interactive terminal required.' >&2; return 2; }
    umask 077
    mkdir -p /usr/local/bin
    file="$(mktemp /usr/local/bin/.ty-oec.XXXXXXXX)"
    trap 'rm -f -- "$file"' EXIT
    cat > "$file" <<'TY_OEC_MENU_EOF'
#!/usr/bin/python3 -I
"""TY Gateway OEC local operator menu. No inbound listener or saved Cloud password."""
import base64
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile

BIN = Path("/usr/local/bin")
EXEC = Path("/usr/local/libexec")
AGENT = Path("/var/lib/ty-gateway")
BOOT = Path("/var/lib/ty-gateway-bootstrap")
CACHE = Path("/var/lib/ty-gateway-dae")
KEY = Path("/etc/ty-gateway/release-public.pem")
FETCH = BIN / "ty-release-fetch"
R2 = "https://oec.uutec.net"
RELEASE_REPO = "tikkacn/TY-Gateway-Releases"
BASE = "https://github.com/" + RELEASE_REPO + "/releases/download/"
KEY_HASH = "78756e159ec392b52b146b049db79b0d94848ee10359841f58877aad192f1a3f"
BOOTSTRAPS = {
    "0.8.14": "b17ae7d9334c30f107b9d2694dcc5bac11ac272df7411035490e4b53bef4a8e6",
    "0.8.13": "65daf449e3a2bef666fee479d75897d9e771a9f6f8ede1eb325d30a583c48e8e",
    "0.8.12": "b84cea33f10e54266c8fcf302ecb27840a5eba0ff44ea2cde917fb82b9f1cdba",
    "0.8.11": "868c2e8468d7cf10c9a6cc4ceebd05f5a0632d037685f064a83ea10000e38936",
    "0.8.10": "e8a02e2c233472c5da7c537b1b4cc0a351efe261041ac45e9220a1beb17ee13a",
    "0.8.9": "4cb65f5b1c09d45ec022a8a2f69b3a60bda25a18262fbcec285ee8588c226b5b",
    "0.8.8": "d8116133aee1d3b8778d8ace10e5036387813b5f9498b7f9afd3ac7e22ac9ee2",
    "0.8.7": "e121a41ec8bab78c1f096e71fb2dbb8cfe48bd2534f6f56377d8283e338a19e0",
    "0.8.6": "13c7594d916f08b67f24601e9571180dc218b4c124510b25a5371a2f4d8bdf25",
    "0.8.5": "8eac984fe808581b07e4f4dd8fff8b582730be226f40e33c55436ca0a5adcd83",
    "0.8.4": "eefdad01931107f70298735143a4962817258e82ff7b3e9691dbccbdd322fe1b",
    "0.8.2": "aae4a19cf620e3a5b4d595f35c09cdb7c982f8f36b5fe6e07d7556ae1dda8f03",
    "0.8.1": "485aa09848589549cc9711fcf54ca2e8aa4b17e7ad64e9d4fdb21951e911e940",
    "0.8.0": "c31f6c7887c824796d968626d646974faa48d3cf09661e6c392e02a9e651482d",
    "1.0.0": "d54b4b8daa2159a639739a86a97537e730f3598dbe8e5754f92a0bf07a037635",
    "1.0.1": "00ca7c32afc59c1477c05bc23618f7376d6f70355676c0c2b2b0d4fd866c9079",
}
BUILDS = {
    "87244f6d570d612ca22949381485bc2ff61add452d7409dae608266d5f07048e": "0.8.14 Pilot",
    "53a0c7b88993f0263dcf007a0f20968431a76d54c16cc27ee86ceb8e8335dc3c": "0.8.13 Pilot",
    "0fc7be58cc23ce1dc491950d39cc2542be542e685dd4687b0562d01165eb2654": "0.8.12 Pilot",
    "cf4d396c61ffd1cfe00e372af1c284ade3cfa4978ad24a5e49bf0b2e21f6436d": "0.8.11 Pilot",
    "e0cd11072cf5c8b2587c6a338da27a55ab76d13e62b8017a4240e59058721f4c": "0.8.10 Pilot",
    "e83a477a638552135b9ab0742ddfa2fa9eec56c51e9f25d9b93cb1718af47499": "0.8.9 Pilot",
    "6904e37ecc1dce8584aa66fe0e6fc08dfb4d58a995ac41a1b2703f6c01611be6": "0.8.8 Pilot",
    "a5e029d9079c668ff7a9c884b371f6f41dab4c946483867a614ce44a0ad75672": "0.8.7 Pilot",
    "f9d6e0a91f58325aa9d07f51dad1b449c527ad9a4e5d595fe7b5b8ed914311f5": "0.8.6 Pilot",
    "799e5194bfe7abb428a4e159bd5abbbffa27248c092583f4ee3c52f0ccdbbc7f": "0.8.5 Pilot",
    "dc65423c86d7985781eee67a4d6d17ffdcf0d861b519ab3c1a790673b787aac3": "0.8.4 Pilot",
    "11e0a6d99cc95ce26f775d48757ee0b13a5f3dd669337e655c7e8597a5cb46c0": "1.0.0",
    "08a4a0b3f6d22ca7b1dfd23ef39389eb32d827cffbef1a5a452f008d54286433": "1.0.1 Preview (旧包)",
    "d29b07ea5f4db329a9d19b80403d04ab1430492a6743d78266a55f106fb4e893": "1.0.1 Preview",
    "f9db3c5b851ef0d66c42bdef12c117a703dd1e26e457a45d40fae12cabbd5889": "1.0.2 Preview",
}
OVERLAY = "ty-gateway-oec-overlay.tar.gz"
PINS = {
    "release.json": "9c76162fb0d5c3332eb60cf073e5e25503188d2502333069003014725b6eb813",
    OVERLAY: "653dc12cae05efbd75543e7483308bdc57369d07dfd63bf2385bff8def435b96",
    "dae-linux-arm64-v2.1.1.deb": "e7ecc9600df20163e90b9cab018f522e090996993c971ad0c271fb5b33c3a387",
    "dae-linux-arm64-v2.1.3.deb": "199e4fb7510e5af1f3bc4db6cc5204d6bd87772322a1eb70fbe6d0d992a7ab02",
}
CURRENT_FACTORY = "7ea3ed48d0805835875b28e8b6d89fabc02b97cd11c7797de113e268b417ae73"
TOOLS = {
    "ty-factory-reset": "a21435c6ca8e41c60aec0b49348aee86d820b320ca69942266276eec9ce4df5d",
    "ty-dae-switch": "dcb1ec2c369d58d77066875c2a5721a774257c36fe8a0b86bd39d00f841f63aa",
}
RK = Path("/dev/vendor_storage")
NET = Path("/sys/class/net")
DT = Path("/proc/device-tree")
FACTORY_HOLD = Path("/run/ty-factory.hold")


def require(test, reason):
    if not test:
        raise RuntimeError(reason)


def paint(text, style):
    if (not style or not sys.stdout.isatty() or "NO_COLOR" in os.environ
            or os.environ.get("TERM", "").lower() in ("", "dumb", "unknown")):
        return text
    return f"\033[{style}m{text}\033[0m"


def ask(prompt):
    return input(prompt + paint(" > ", "1;36")).strip()


def consent(text):
    return ask(text + " [y/N]").lower() == "y"


def digest(path):
    if path.is_symlink() or not path.is_file():
        return None
    h = hashlib.sha256()
    with path.open("rb") as fp:
        for block in iter(lambda: fp.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def run(*args):
    subprocess.run(args, check=True)


# GitHub determines the guest-visible list, never the signing key or an
# arbitrary download URL. The project uses numeric X.Y.Z with a separate channel.
API = "https://api.github.com/repos/" + RELEASE_REPO + "/releases"
PUB = b"""-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAFKXVtbn5xBRUdVM9k/xrP4LQ7bdSsPM0TLmdCiKBgU0=
-----END PUBLIC KEY-----
"""
VERSION = r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}"
VERIFIER = "ty-release-fetch-linux-arm64"
SCRIPT = "bootstrap-oec.sh"
REQUIRED = {SCRIPT, "release.json", VERIFIER, OVERLAY}
CURL = ("curl", "--disable", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
        "--connect-timeout", "12", "--retry", "2")
TEMPLATE_HASH = "1ad972e2c4b59a50806ceeeba999aac6f6665f0613e2a1da42e009124a296c59"


def parts(version):
    return tuple(map(int, version.split(".")))


def page(number, probe=False):
    timing = ["--connect-timeout", "3", "--max-time", "6", "--retry", "0"] if probe else ["--max-time", "30"]
    raw = subprocess.check_output([*CURL, *timing, "--max-filesize", str(16 << 20),
                                   "-H", "Accept: application/vnd.github+json",
                                   f"{API}?per_page=100&page={number}"], stderr=subprocess.DEVNULL)
    data = json.loads(raw)
    require(isinstance(data, list), "GitHub 版本目录不可用。")
    return data


def reconcile(primary, backup):
    a, b = ({r[0]: r for r in rows} for rows in (primary, backup))
    require(all(a[v] == b[v] for v in a.keys() & b.keys()),
            "同版本的通道或摘要冲突，停止安装。")
    require(a.keys() <= b.keys() or b.keys() <= a.keys(),
            "两个目录各有缺失，请核对发布状态。")
    if a.keys() < b.keys():
        print("R2 目录缺少版本，已使用独立发布仓库的完整目录。")
        return backup
    if b.keys() < a.keys():
        print("独立发布仓库目录缺少版本，使用 R2 目录。")
    return primary


def catalog():
    print("正在查询 TY 版本目录…", flush=True)
    try:
        raw = subprocess.check_output([*CURL, "--max-time", "15", "--retry", "0",
                                       "--max-filesize", str(4 << 20), R2 + "/dist/v1/catalog.json"],
                                      stderr=subprocess.DEVNULL)
    except subprocess.CalledProcessError as error:
        if error.returncode not in NETWORK_ERRORS:
            raise
    else:
        data = json.loads(raw)
        require(isinstance(data, list) and data, "R2 目录格式无效，停止安装。")
        primary = read_catalog(lambda n: data[(n-1)*100:n*100])
        try:
            backup = read_catalog(lambda n: page(n, probe=True))
        except subprocess.CalledProcessError as error:
            if error.returncode not in NETWORK_ERRORS:
                raise
            print("备用目录暂不可用，使用 R2，无法确认是否已有更新。")
            return primary
        return reconcile(primary, backup)
    print("R2 暂不可用，改用 GitHub 发布源。")
    return read_catalog(page)


def read_catalog(reader):
    found = {}
    for number in range(1, 101):
        try:
            rows = reader(number)
        except (ValueError, OSError) as error:
            raise RuntimeError("无法取得完整版本目录，请检查网络或稍后重试。未选择任何版本。") from error
        for item in rows:
            tag = item.get("tag_name", "")
            if (item.get("draft") is not False or not item.get("published_at")
                    or type(item.get("prerelease")) is not bool
                    or not re.fullmatch("v" + VERSION, tag)):
                continue
            assets = {}
            for asset in item.get("assets", []):
                name = asset.get("name", "")
                if name not in REQUIRED and not re.fullmatch("dae-linux-arm64-v" + VERSION + r"\.deb", name):
                    continue
                if (asset.get("state") == "uploaded" and asset.get("size", 0) > 0
                        and re.fullmatch("sha256:[a-f0-9]{64}", asset.get("digest") or "")):
                    require(name not in assets, "同名发行文件重复。")
                    assets[name] = asset["digest"][7:]
            if not REQUIRED <= assets.keys():
                continue
            version = tag[1:]
            channel = "pilot" if item["prerelease"] else "stable"
            row = (version, channel, assets)
            require(version not in found or found[version] == row, "版本目录更新中，请重新选择。")
            found[version] = row
        if len(rows) < 100:
            require(found, "未找到具有完整安装文件和摘要的公开版本。")
            return sorted(found.values(), key=lambda row: parts(row[0]), reverse=True)
    raise RuntimeError("GitHub 版本目录分页异常，未执行安装。")


def label(row):
    return "v" + row[0] + (" 预览版" if row[1] == "pilot" else " 正式版")


def select_release(choice, newer_than=None):
    rows = catalog()
    if newer_than:
        rows = [r for r in rows if parts(r[0]) > parts(newer_than)]
    if choice in ("4", "5"):
        channel = "pilot" if choice == "4" else "stable"
        rows = [r for r in rows if r[1] == channel]
        require(rows, "该通道没有可安装的新版本。")
        return rows[0]
    require(rows, "未找到可升级版本。")
    for i, row in enumerate(rows, 1):
        print(f" {i:>3}   {label(row)}")
    pick = ask("输入序号或完整版本号（可带 v），0 返回")
    if pick in ("", "0"):
        return None
    if re.fullmatch("[1-9][0-9]{0,5}", pick) and int(pick) <= len(rows):
        return rows[int(pick) - 1]
    for row in rows:
        if pick in (row[0], "v" + row[0]):
            return row
    raise RuntimeError("没有这个版本，请从列表选择。")


# Only transport failures (including missing objects) can select another
# mirror. A successful response with unexpected content always stops the job.
NETWORK_ERRORS = {5, 6, 7, 16, 18, 22, 28, 35, 52, 55, 56, 92}


def asset_key(version, name):
    if name == OVERLAY:
        return f"releases/{version}/{name}"
    return f"dist/v1/{version}/{name}"


def mirrored_file(directory, version, name, pin):
    require(re.fullmatch(VERSION, version) and (name in REQUIRED or
            re.fullmatch("dae-linux-arm64-v" + VERSION + r"\.deb", name))
            and re.fullmatch("[a-f0-9]{64}", pin), "发行文件名、版本或摘要错误。")
    target = directory / name
    limit = 512 << 20 if name == OVERLAY else (1 << 20 if name in (SCRIPT, "release.json") else 96 << 20)
    urls = [R2 + "/" + asset_key(version, name), BASE + "v" + version + "/" + name]
    print("下载并校验", name, flush=True)
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        partial = Path(tmp) / name
        for url in urls:
            try:
                run(*CURL, "--retry", "0", "--speed-time", "20", "--speed-limit", "512",
                    "--max-time", "300", "--max-filesize", str(limit), "-o", partial, url)
            except subprocess.CalledProcessError as error:
                if error.returncode not in NETWORK_ERRORS:
                    raise
                partial.unlink(missing_ok=True)
                continue
            require(digest(partial) == pin, name + " 摘要不符，停止操作。")
            os.replace(partial, target)
            return target
    raise RuntimeError(name + " 所有下载源均不可用。")


def get_asset(directory, row, name):
    version, _, assets = row
    require(name in assets, "该版本没有所需的发行文件。")
    return mirrored_file(directory, version, name, assets[name])


def local_kit(directory, row, source, selected=None):
    # Archived installers point to the original GitHub repository. Supply
    # their exact local kit instead of changing verified shell code.
    require("--package-dir)" in source, "当前安装器不支持本地安装包，请更新菜单。")
    for name in ("release.json", OVERLAY, VERIFIER):
        if digest(directory / name) != row[2][name]:
            get_asset(directory, row, name)
    if "--dae-sha256)" in source:
        require(selected is not None, "请选择 DAE 版本。")
        version, pin, size = selected
        require(re.fullmatch(VERSION, version) and re.fullmatch("[a-f0-9]{64}", pin)
                and DAE_PINS.get(version, pin) == pin, "DAE 版本或摘要无效。")
        name = f"dae-linux-arm64-v{version}.deb"
        if name in row[2]:
            require(row[2][name] == pin and DAE_MIRROR_SIZES.get(version, size) == size,
                    "所选 DAE 与镜像记录不一致。")
            get_asset(directory, row, name)
        else:
            os.replace(dae_package(directory, selected), directory / name)
        return ["--package-dir", directory, "--dae-version", version, "--dae-sha256", pin]
    debs = [k for k in row[2] if k.endswith(".deb")]
    if debs:
        for name in debs:
            get_asset(directory, row, name)
    else:
        # 0.8.x gets its pinned default from the compatible stable kit.
        name = "dae-linux-arm64-v2.1.1.deb"
        fetch(directory, name, "1.0.0")
        os.link(directory / name, directory / "dae-linux-arm64.deb")
    return ["--package-dir", directory]


def verify_bundle(directory, row):
    version, channel, assets = row
    envelope = json.loads(get_asset(directory, row, "release.json").read_bytes())
    require(envelope["format_version"] == 1 and hashlib.sha256(PUB).hexdigest() == KEY_HASH,
            "清单格式或项目公钥错误。")
    raw = base64.b64decode(envelope["manifest"], validate=True)
    sig = base64.b64decode(envelope["signature"], validate=True)
    require(len(sig) == 64 and 0 < len(raw) < 65536, "清单格式错误。")
    for name, data in (("key.pem", PUB), ("manifest", raw), ("sig", sig)):
        (directory / name).write_bytes(data)
    try:
        subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin",
                        "-inkey", directory / "key.pem", "-in", directory / "manifest",
                        "-sigfile", directory / "sig"], capture_output=True, check=True, timeout=15)
    except (OSError, subprocess.SubprocessError) as error:
        raise RuntimeError("签名验证未通过，请确认 OpenSSL 3 可用及文件来源正确。") from error
    manifest = json.loads(raw)
    require(manifest["format_version"] == 1 and manifest["product"] == "ty-gateway"
            and manifest["platform"] == "linux-arm64" and manifest["channel"] == channel
            and manifest["version"] == version and manifest["sha256"] == assets[OVERLAY]
            and manifest["artifact"] == f"releases/{version}/{OVERLAY}"
            and type(manifest["size"]) is int and 0 < manifest["size"] <= 512 << 20,
            "签名清单与所选版本、通道或安装包不符。")
    return manifest


def signed_sources(directory, row, manifest):
    archive = get_asset(directory, row, OVERLAY)
    require(archive.stat().st_size == manifest["size"], "签名包大小不符。")
    # Read only the build metadata. Never extract untrusted paths as root.
    with tarfile.open(archive, "r:gz") as tar:
        matches = [entry for entry in tar if re.fullmatch(r"[A-Za-z0-9_.-]+/overlay-manifest\.json", entry.name)]
        require(len(matches) == 1 and matches[0].isfile() and matches[0].size <= 65536,
                "缺少唯一的构建说明。")
        meta = json.loads(tar.extractfile(matches[0]).read().decode("utf-8-sig"))
    sources = meta["source_sha256"]
    require(sources["release_fetch"] == row[2][VERIFIER], "验签程序与签名包不匹配。")
    return sources


def template_hash(source, row):
    version, channel, pins = row
    values = {
        "release_version": (version, "RELEASE_VERSION"),
        "channel": (channel, "RELEASE_CHANNEL"),
        "fetch_sha256": (pins[VERIFIER], "FETCH_SHA256"),
        "public_key_base64": (base64.b64encode(PUB).decode(), "PUBLIC_KEY_BASE64"),
    }
    r2 = "https://oec.uutec.net"
    mirror = "r2_release_url=''" not in source.splitlines()
    values["r2_release_url"] = (f"{r2}/releases/{version}" if mirror else "", "R2_RELEASE_URL")
    values["r2_fetch_url"] = (f"{r2}/bootstrap/{version}/{VERIFIER}" if mirror else "", "R2_FETCH_URL")
    lines = source.split("\n")
    for key, (value, variable) in values.items():
        line = f"{key}='{value}'"
        require(lines.count(line) == 1, "安装脚本参数与所选版本不匹配。")
        lines[lines.index(line)] = f"{key}='@{variable}@'"
    return hashlib.sha256("\n".join(lines).encode()).hexdigest()


def prepare_script(directory, row):
    version, channel, assets = row
    script = get_asset(directory, row, SCRIPT)
    source = script.read_bytes().decode("utf-8")
    require(f"release_version='{version}'" in source.splitlines()
            and f"channel='{channel}'" in source.splitlines()
            and f"fetch_sha256='{assets[VERIFIER]}'" in source.splitlines()
            and f"public_key_sha256='{KEY_HASH}'" in source.splitlines(), "安装器与通道、版本或公钥不匹配。")
    # Older scripts were individually reviewed and pinned. Later templates
    # are covered by the signed overlay; the GitHub API digest alone never
    # authorizes a new root installer.
    if BOOTSTRAPS.get(version) != assets[SCRIPT]:
        manifest = verify_bundle(directory, row)
        sources = signed_sources(directory, row, manifest)
        require(template_hash(source, row) == sources.get("bootstrap_template", TEMPLATE_HASH),
                "安装模板与签名包不符，请更新菜单。")
    return script, source


# Query upstream independently of TY. Never follow a URL supplied in JSON.
DAE_API = "https://api.github.com/repos/daeuniverse/dae/releases"
DAE_BASE = "https://github.com/daeuniverse/dae/releases/download/"
DAE_BIN = Path("/usr/bin/dae")
DAE_CONFIG = Path("/etc/dae/config.dae")
DAE_PINS = {
    "2.1.3": PINS["dae-linux-arm64-v2.1.3.deb"],
    "2.1.2": "10fae372c061fd683d34024bb1d3c036d0280592aa8c4db7742192e45c524d2d",
    "2.1.1": PINS["dae-linux-arm64-v2.1.1.deb"],
    "2.0.0": "e8d5bfed994e1455ecb97eade5e3687d48d95c762c44b4a06f62862e4529bf22",
    "1.1.0": "a49ffb529dbe7c68ba772322afb61b6dbe7f1e0e6de47da22af9e62a51a6e197",
}


DAE_MIRROR_SIZES = {"2.1.3": 10834980, "2.1.1": 10413244}


class DaeUnavailable(RuntimeError):
    pass


def dae_api(suffix):
    try:
        raw = subprocess.check_output([*CURL, "--connect-timeout", "4", "--max-time", "10",
                                       "--retry", "0", "--max-filesize", str(16 << 20),
                                       "-H", "Accept: application/vnd.github+json", DAE_API + suffix],
                                      stderr=subprocess.DEVNULL)
        return json.loads(raw)
    except subprocess.CalledProcessError as e:
        if e.returncode in NETWORK_ERRORS:
            raise DaeUnavailable("DAE 官方接口暂不可用。") from e
        raise


def dae_release(item):
    tag = item.get("tag_name", "")
    if (item.get("draft") is not False or item.get("prerelease") is not False
            or not item.get("published_at") or not re.fullmatch("v" + VERSION, tag)):
        return None
    matches = [a for a in item.get("assets", []) if a.get("name") == "dae-linux-arm64.deb"]
    if len(matches) != 1:
        return None
    asset = matches[0]
    pin = asset.get("digest") or ""
    size = asset.get("size")
    if (asset.get("state") != "uploaded" or type(size) is not int or not 0 < size <= 96 << 20
            or not re.fullmatch("sha256:[0-9a-f]{64}", pin)):
        return None
    version = tag[1:]
    require(DAE_PINS.get(version, pin[7:]) == pin[7:], f"DAE {version} 官方摘要发生变化，停止安装。")
    return version, pin[7:], size


def dae_catalog():
    found = {}
    for n in range(1, 101):
        rows = dae_api(f"?per_page=10&page={n}")
        require(isinstance(rows, list), "DAE 版本列表不可用。")
        for item in rows:
            row = dae_release(item)
            if row:
                require(row[0] not in found or found[row[0]] == row, "DAE 目录更新中，请重试。")
                found[row[0]] = row
        if len(rows) < 10:
            require(found, "没有可校验的 ARM64 DAE 正式版。")
            return sorted(found.values(), key=lambda r: parts(r[0]), reverse=True)
    raise RuntimeError("DAE 版本目录分页异常。")


def select_dae():
    choice = choose("选择 DAE", ("官方最新正式版", "手动指定版本", "已核验备用版本（不查询官方接口）"), "取消")
    if choice in ("0", ""):
        return None
    require(choice in ("1", "2", "3"), "选择无效，未安装。")
    if choice != "3":
        print("正在查询 daeuniverse/dae…", flush=True)
        try:
            if choice == "1":
                row = dae_release(dae_api("/latest"))
                require(row, "最新正式版缺少可校验的 ARM64 deb，请手动选择其他版本。")
                return row
            rows = dae_catalog()
        except DaeUnavailable:
            print("官方接口暂不可用，无法确认最新版本。")
            choice = "3"
    if choice == "3":
        print("请选择已核验的备用版本。")
        rows = [(v, DAE_PINS[v], size) for v, size in DAE_MIRROR_SIZES.items()]
    for i, row in enumerate(rows, 1):
        print(f" {i:>3}   DAE {row[0]}")
    pick = ask("输入序号或版本号（可带 v），0 取消")
    if pick in ("", "0"):
        return None
    for i, row in enumerate(rows, 1):
        if pick in (str(i), row[0], "v" + row[0]):
            return row
    raise RuntimeError("DAE 版本不在官方可校验列表中。")


def dae_package(directory, row):
    version, pin, size = row
    require(re.fullmatch(VERSION, version) and DAE_PINS.get(version, pin) == pin,
            "DAE 版本或摘要无效。")
    package = directory / "upstream.deb"
    print("下载并核对官方 DAE", version, flush=True)
    if version in DAE_MIRROR_SIZES:
        require(size == DAE_MIRROR_SIZES[version], "DAE 安装包大小与已核验记录冲突。")
        name = f"dae-linux-arm64-v{version}.deb"
        cached = CACHE / name
        if digest(cached) == pin:
            shutil.copyfile(cached, package)
        else:
            with tempfile.TemporaryDirectory(dir=directory) as td:
                os.replace(mirrored_file(Path(td), "1.0.1", name, pin), package)
    else:
        run(*CURL, "--max-time", "300", "--max-filesize", str(size), "-o", package,
            DAE_BASE + "v" + version + "/dae-linux-arm64.deb")
    require(package.stat().st_size == size and digest(package) == pin, "DAE 安装包校验失败。")
    for field, expected in (("Architecture", "arm64"), ("Version", version)):
        value = subprocess.check_output(["dpkg-deb", "-f", package, field], text=True).strip()
        require(value == expected, "DAE 包架构或版本不匹配。")
    return package


def dae_binary(directory, row):
    """Stage only the upstream executable. Never run a deb maintainer script."""
    package = dae_package(directory, row)
    binary = directory / "dae-candidate"
    # Read just one regular file, ignoring archive paths, symlinks and hooks.
    with tempfile.TemporaryFile(dir=directory) as archive:
        subprocess.run(["dpkg-deb", "--fsys-tarfile", package], check=True, stdout=archive, timeout=90)
        archive.seek(0)
        with tarfile.open(fileobj=archive, mode="r:") as tar:
            matches = [m for m in tar if m.name in ("./usr/bin/dae", "usr/bin/dae")]
            require(len(matches) == 1 and matches[0].isfile() and 20 <= matches[0].size <= 192 << 20,
                    "DAE 包缺少唯一有效的程序文件。")
            with tar.extractfile(matches[0]) as src, binary.open("xb") as dst:
                header = src.read(20)
                require(header[:6] == b"\x7fELF\x02\x01" and header[18:20] == b"\xb7\x00",
                        "DAE 程序并非 ARM64。")
                dst.write(header)
                shutil.copyfileobj(src, dst)
    return binary


def check_version(binary, version):
    info = subprocess.check_output([binary, "--version"], stderr=subprocess.STDOUT, text=True, timeout=15)
    require(re.search(r"(?<![0-9.])" + re.escape(version) + r"(?![0-9.])", info.split("\n", 1)[0]),
            "DAE 实际版本与选择不符，请选 1 查看状态。")


def validate_dae(binary, version):
    check_version(binary, version)
    # Parser errors can contain subscription credentials.
    result = subprocess.run([binary, "validate", "-c", DAE_CONFIG], stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
    require(result.returncode == 0, "所选 DAE 无法通过当前配置校验。")


UPDATE = Path("/var/lib/ty-gateway-update")
LOCKS = (Path("/run/ty-gateway-bootstrap.lock"), UPDATE / "operation.lock",
         Path("/run/ty-gateway-dae-switch.lock"))


def require_stopped():
    state = optional("systemctl", "show", "-p", "ActiveState", "--value", "dae.service")
    require(state in ("inactive", "failed"), "在线指定版本仅适用于已停止代理的设备。")


def apply_dae(binary, version):
    # The stock installer owns systemd, geo data and policy. Only change the
    # executable on an inactive gateway, retaining the original inode for rollback.
    require(DAE_BIN.is_file() and not DAE_BIN.is_symlink() and DAE_CONFIG.is_file()
            and (DAE_CONFIG.parent / "ty-gateway/managed.dae").is_file(),
            "未找到完整的 TY 托管 DAE，请检查软件安装状态。")
    UPDATE.mkdir(mode=0o700, exist_ok=True)
    require(not UPDATE.is_symlink() and UPDATE.stat().st_uid == os.geteuid()
            and not UPDATE.stat().st_mode & 0o022, "更新目录权限异常。")
    with contextlib.ExitStack() as stack:
        for path in LOCKS:
            lock = stack.enter_context(path.open("ab"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(not (UPDATE / "pending.json").exists(), "软件更新尚未完成。")
        require_stopped()
        scratch = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=DAE_BIN.parent)))
        candidate, old = scratch / "next", scratch / "old"
        shutil.copyfile(binary, candidate)
        candidate.chmod(0o755)
        validate_dae(candidate, version)
        require_stopped()
        os.link(DAE_BIN, old)
        os.replace(candidate, DAE_BIN)
        try:
            validate_dae(DAE_BIN, version)
            require_stopped()
        except BaseException:
            os.replace(old, DAE_BIN)
            raise
    print("DAE 版本和本机配置校验通过。")



# Fixed, independently pinned fallback tools for already-installed boxes.
def fetch(directory, name, version="1.0.1"):
    expected = BOOTSTRAPS[version] if name == "bootstrap-oec.sh" else PINS[name]
    return mirrored_file(directory, version, name, expected)


def installed():
    actual = digest(FETCH)
    if not actual:
        return "未安装" if not FETCH.exists() else "未知版本"
    current = UPDATE / "current.json"
    if current.is_file() and not current.is_symlink() and current.stat().st_size < 16384:
        try:
            record = json.loads(current.read_bytes())
            if (record.get("verifier") == actual and re.fullmatch(VERSION, record["version"])
                    and record["channel"] in ("stable", "pilot")):
                return record["version"] + (" Preview" if record["channel"] == "pilot" else "")
        except (ValueError, KeyError, TypeError, AttributeError):
            pass
    receipt = BOOT / "menu-release.json"
    if receipt.is_file() and not receipt.is_symlink() and receipt.stat().st_size <= 512:
        try:
            data = json.loads(receipt.read_bytes())
            if (data["verifier"] == actual and re.fullmatch(VERSION, data["version"])
                    and data["channel"] in ("stable", "pilot")):
                return data["version"] + (" Preview" if data["channel"] == "pilot" else "")
        except (TypeError, KeyError, ValueError):
            pass
    return BUILDS.get(actual, "未知版本")


def remember_install(row):
    # Distinct legacy versions can share a verifier. Never assume that a later
    # self-update or an incomplete installation is this selected release.
    version, channel, assets = row
    if digest(FETCH) != assets[VERIFIER] or digest(KEY) != KEY_HASH:
        print("安装结果与目标版本不符，未记录版本。请检查设备状态。")
        return
    BOOT.mkdir(mode=0o700, exist_ok=True)
    info = BOOT.lstat()
    require(BOOT.resolve() == BOOT and info.st_uid == os.geteuid() and not info.st_mode & 0o022,
            "预装记录目录权限异常。")
    fd, temp = tempfile.mkstemp(dir=BOOT)
    with os.fdopen(fd, "w") as out:
        json.dump(dict(version=version, channel=channel, verifier=assets[VERIFIER]), out)
        out.flush()
        os.fsync(out.fileno())
    os.replace(temp, BOOT / "menu-release.json")
    # First installs bypass apply-local. Seed the updater only if there is no
    # prior receipt, so a new preview cannot be offered an older stable build.
    if parts(version) >= (1, 0, 3) and not os.path.lexists(UPDATE / "current.json"):
        UPDATE.mkdir(mode=0o700, exist_ok=True)
        info = UPDATE.lstat()
        require(UPDATE.resolve() == UPDATE and info.st_uid == os.geteuid() and not info.st_mode & 0o077,
                "升级记录目录权限异常。")
        with (UPDATE / "operation.lock").open("a+b") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if os.path.lexists(UPDATE / "pending.json") or os.path.lexists(UPDATE / "current.json"):
                return
            with tempfile.TemporaryDirectory(dir=UPDATE) as folder:
                receipt = Path(folder) / "initial.json"
                with receipt.open("x") as out:
                    os.fchmod(out.fileno(), 0o600)
                    json.dump(dict(format_version=1, version=version, channel=channel,
                                   verifier=assets[VERIFIER], remote_maintenance_protocol=1), out)
                    out.flush()
                    os.fsync(out.fileno())
                os.link(receipt, UPDATE / "current.json")


def existing():
    require(re.fullmatch(VERSION, installed().split()[0]) and digest(KEY) == KEY_HASH,
            "未识别到受支持的 TY 安装和公钥，请先查看状态。")


def stage(d, row=None):
    existing()
    version, channel = row[:2] if row else ("1.0.1", "pilot")
    for name in ("release.json", OVERLAY):
        if row:
            get_asset(d, row, name)
        else:
            fetch(d, name)
    cache = d / "cache"
    cache.mkdir(mode=0o700)
    result = json.loads(subprocess.check_output(
        [FETCH, "stage-local", "-json", "-channel", channel, "-public-key", KEY,
         "-output-dir", cache, "-bundle", d / "release.json", "-artifact", d / OVERLAY]))
    staged = Path(result["staged"])
    require(result["version"] == version and result["channel"] == channel and staged.is_absolute() and staged.resolve() == staged
            and cache in staged.parents, "签名包版本或路径不符。")
    return staged / "payload/usr/local/bin"


@contextlib.contextmanager
def helper(name):
    existing()
    tool = BIN / name
    approved = {TOOLS[name]}
    if name == "ty-factory-reset":
        approved.add(CURRENT_FACTORY)
    if digest(tool) in approved:
        yield tool
        return
    print("当前设备缺少新版工具，本次将从签名包临时加载，不升级系统。")
    with tempfile.TemporaryDirectory() as tmp:
        tool = stage(Path(tmp)) / name
        require(digest(tool) in approved, "签名包内的工具校验失败。")
        yield tool


def status():
    print("TY 软件", installed(), "   内核", platform.release())
    if (BOOT / "factory.pending").exists():
        print("上次封装未完成，请检查 Cloud 后选 8 继续。")
    elif FACTORY_HOLD.exists():
        print("本次已封装，请关机。")
    elif (AGENT / "credentials.json").is_file():
        print("本机有身份凭据，云端激活及在线状态请以后台为准。")
    else:
        print("本机无已保存的身份凭据。")
    styles = {"active": "32", "failed": "1;31", "activating": "33", "deactivating": "33"}
    for name, label in (("ty-gateway-agent", "Agent"), ("ty-gateway-local", "本地管理"),
                        ("dae", "DAE"), ("ty-gateway-lan", "DHCP/DNS")):
        state = subprocess.run(["systemctl", "is-active", name + ".service"],
                               capture_output=True, text=True).stdout.strip()
        print(f"  {label}  " + paint(state or "未知", styles.get(state)))
    if Path("/usr/bin/dae").is_file():
        run("/usr/bin/dae", "--version")
    if (BIN / "ty-gateway-local").exists():
        ip = subprocess.check_output(["ip", "-j", "-4", "address", "show", "up"])
        for device in json.loads(ip):
            for item in device.get("addr_info", []):
                if item["scope"] == "global":
                    print(f"本地管理 http://{item['local']}:8088")


def choose_ty():
    pick = choose("选择 TY Gateway", ("最新正式版", "最新预览版", "手动指定版本"), "取消")
    if pick in ("", "0"):
        return None
    require(pick in ("1", "2", "3"), "选择无效，未安装。")
    return select_release({"1": "5", "2": "4", "3": "6"}[pick])


def has_ty():
    return ((AGENT / "credentials.json").exists() or FETCH.exists() or
            (BIN / "ty-gateway-agent").exists() or
            ((BOOT / "state").is_file() and (BOOT / "state").read_text().strip() == "complete"))


def install(on_confirm=None):
    state = BOOT / "state"
    retry = state.is_file() and state.read_text().strip() == "in-progress"
    require(not FACTORY_HOLD.exists() and not (BOOT / "factory.pending").exists(),
            "设备处于封装流程，禁止预装。")
    require(not (AGENT / "credentials.json").exists() and (retry or not has_ty()),
            "已有安装，重试初始化请选 10，升级请选 11。")
    print("\nTY Gateway  ·  OEC 一键安装向导")
    if retry:
        print("发现中断的预装，请按原软件及 DAE 版本重试。")
    review = ask("安装前是否核对 SN 和 MAC？[Y/n，0 退出，m 维护菜单]").lower()
    if review == "m":
        return "menu"
    if review == "0":
        return
    require(review in ("", "y", "yes", "n", "no"), "选择无效，已退出安装。")
    identity = install_identity(review not in ("n", "no"))
    if not identity:
        return
    row = choose_ty()
    if not row:
        return
    print("已选", label(row))
    dae = select_dae()
    if not dae:
        return
    version = dae[0]
    print("\n确认安装")
    print("  有线网口", identity[0], "  MAC", identity[1])
    print("  TY Gateway", label(row), "   DAE", version)
    print("请确保 MAC 唯一并已预登记。联网可能自动激活。")
    if not consent("确认开始安装？"):
        return
    if on_confirm:
        on_confirm()
    with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
        directory = Path(tmp)
        script, source = prepare_script(directory, row)
        if "--dae-sha256)" in source:
            binary = None
            options = local_kit(directory, row, source, dae)
        else:
            # Historical signatures bind their original kit and install sequence.
            options = []
            name = f"dae-linux-arm64-v{version}.deb"
            # Use stock switches where possible. Never edit a verified installer.
            if ("--dae-version)" in source and row[1] == "pilot" and
                    row[2].get(name) == dae[1] and version in ("2.1.1", "2.1.3")):
                options = ["--dae-version", version]
            native = bool(options) or (version == "2.1.1" and
                                       (row[1] == "stable" or "--dae-version)" not in source)
                                       and BOOTSTRAPS.get(row[0]) == row[2][SCRIPT])
            binary = None
            if not native:
                print("先核验所选 DAE，再由原安装器部署基础版本，最后切换并校验。")
                binary = dae_binary(directory, dae)
            options.extend(local_kit(directory, row, source))
        require(identity_snapshot() == identity, "网口、MAC 或 SN 已变化，已退出安装。")
        pending = False
        try:
            run("bash", script, *options)
        except subprocess.CalledProcessError as error:
            if not (error.returncode == 3 and state.is_file() and state.read_text().strip() == "complete"):
                raise RuntimeError(f"TY 安装未完成，退出码 {error.returncode}。请检查上方提示。") from error
            pending = True
        remember_install(row)
        try:
            if binary is not None:
                apply_dae(binary, version)
            else:
                check_version(DAE_BIN, version)
        except (RuntimeError, OSError, subprocess.SubprocessError, tarfile.TarError) as error:
            detail = str(error) if isinstance(error, RuntimeError) else type(error).__name__
            raise RuntimeError(f"TY 已安装，但 DAE {version} 未通过最终核验。{detail} "
                               "请先用菜单 1 查看实际版本，用 9 重试，暂勿交付。") from error
        print("软件安装完成", label(row), "  DAE", version)
        if pending:
            print("初始化尚未完成，请检查 MAC、订阅和 Cloud 后选 10 重试。")
    return "done"



# The 1.0.3 update service rejects same-version packages. For this opt-in
# repair, replace only a recognized Agent with the one in the signed release.
RESTART_AGENT = "0af6bcaf58bbfaf2ca61f94260a4c98d8672b8a9093eacedc0ce96976fa24112"
EARLIER_103 = {
    "874a190bf684a122ccca5072a2404b35f9426e5b33448223855ab4e80f756914":
        "4e76480888d896618d3d50de1bdaaada2615029a840141950e7c5528e389f95c",
    "888027acba4bf836db853a04e20b2db09571c64a131c59639a2bac897b7ffb9d":
        "ed21ec4c23443d5ef049fb1037038929b418319e478984622d89055537c75e25",
    "69426a2287171a1a2052dd327f71f8e4bcb59adb8bb6fa15c3a0df05d4ed4235":
        "fdb874e475d879ec02fe850a9ee36675a9d3e535be2302f0e9d83f4801b161ba",
    "455d4836d897d2f5a4853807eef2c7d865ae4936b03b33253bfe947d51e7e932":
        "f2cc9868c7f0d0afdfce1b719d27750e1944bb941e3e7325ebc4b979039d1bc1",
}


def patch_restart_agent():
    existing()
    target = BIN / "ty-gateway-agent"
    require(installed() == "1.0.3", "仅适用已安装的 1.0.3 正式版。")
    before = digest(target)
    if before == RESTART_AGENT:
        print("已安装重启激活修订，无需重复更新。尚未重启的设备请重启一次。")
        return
    require(before in EARLIER_103 and EARLIER_103[before] == digest(FETCH),
            "当前程序与已知 1.0.3 正式版不匹配，未修改。")
    if not consent("更新 1.0.3 重启激活功能？保留本地密码、网络和 DAE，完成后请手动重启"):
        return
    row = next((r for r in catalog() if r[:2] == ("1.0.3", "stable")), None)
    require(row is not None and row[2].get(OVERLAY) ==
            "0e94cb56393e63dedafee218faae86254bf0927cf46ce0ab52a12be014964e70",
            "未取得对应的 1.0.3 修订包，请先刷新菜单。")
    with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
        agent = stage(Path(tmp), row) / target.name
        require(digest(agent) == RESTART_AGENT, "重启激活程序校验失败。")
        update_agent_file(agent, target, before)
    print("重启激活修订已保存。按 0 退出后执行 sudo reboot，联网后在后台确认。")


def update_agent_file(agent, target, before):
    UPDATE.mkdir(mode=0o700, exist_ok=True)
    require(not UPDATE.is_symlink() and UPDATE.is_dir() and UPDATE.stat().st_uid == os.geteuid()
            and not UPDATE.stat().st_mode & 0o022, "更新目录权限异常。")
    with contextlib.ExitStack() as stack:
        for path in LOCKS:
            lock = stack.enter_context(path.open("ab"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(not any(os.path.lexists(p) for p in
                        (UPDATE / "pending.json", BOOT / "factory.pending", FACTORY_HOLD)),
                "先完成设备上的升级或交付任务。")
        require(installed() == "1.0.3" and digest(target) == before and before in EARLIER_103
                and digest(FETCH) == EARLIER_103[before], "版本已变化，未更新。")
        tmp = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=target.parent)))
        staged, backup = tmp / "next", tmp / "previous"
        with agent.open("rb") as src, staged.open("xb") as dst:
            shutil.copyfileobj(src, dst)
            dst.flush()
            os.fchmod(dst.fileno(), 0o755)
            os.fsync(dst.fileno())
        require(digest(staged) == RESTART_AGENT, "程序写入校验失败。")
        os.link(target, backup)
        os.replace(staged, target)
        try:
            require(digest(target) == RESTART_AGENT, "已恢复旧程序。")
            os.sync()
        except BaseException:
            os.replace(backup, target)
            raise


def upgrade():
    existing()
    current = installed().split()[0]
    print("当前版本", installed())
    options = ("最新正式版", "最新预览版", "选择更高版本")
    if installed() == "1.0.3":
        options += ("补装 1.0.3 重启激活修订",)
    picked = choose("升级 TY", options)
    if picked == "4" and len(options) == 4:
        return patch_restart_agent()
    choice = {"1": "5", "2": "4", "3": "6"}.get(picked)
    if not choice:
        return
    row = select_release(choice, current)
    if not row or not consent(f"升级到 {label(row)}，保留现有 DAE 和身份，管理服务可能短暂中断"):
        return
    version, channel, assets = row
    with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
        d = Path(tmp)
        stage(d, row)
        run(EXEC / "ty-gateway-update", "apply-local", "--channel", channel,
            "--expect-version", version, "--bundle", d / "release.json", "--artifact", d / OVERLAY)
        remember_install(row)


def switch():
    existing()
    choice = choose("切换 DAE 前请关闭代理", ("切到 2.1.3", "切到 2.1.1", "选择最新或指定版本"))
    if choice not in ("1", "2", "3"):
        return
    require_stopped()
    if choice == "3":
        row = select_dae()
    else:
        version = {"1": "2.1.3", "2": "2.1.1"}[choice]
        row = (version, DAE_PINS[version], DAE_MIRROR_SIZES[version])
    if row and consent(f"只切换到 DAE {row[0]}，保留当前配置？"):
        with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
            apply_dae(dae_binary(Path(tmp), row), row[0])


def handoff(check_only):
    if not check_only:
        print("仅限可信的待交付设备，请用局域网直连，主路由应提供 DHCP。")
        print("将撤销旧身份、清理本地数据及升级备份并关机。云端订阅预绑定、方案和备注会保留。")
        if ask("继续请输入大写 RESET，其他输入返回") != "RESET":
            return
    with helper("ty-factory-reset") as tool:
        if not check_only and digest(Path(tool)) != CURRENT_FACTORY:
            print("这是旧版封装工具，需要管理员直连操作。使用一次性封装码请先升级 TY。")
            if not consent("确认使用旧版管理员流程？"):
                return
        run("/usr/bin/python3", "-I", tool, *(["--check"] if check_only else []))
    if not check_only:
        raise SystemExit(0)


# Rockchip BSP 6.1. Read SN and LAN only, never issue a write ioctl.
SN, LAN = 1, 3
MAGIC = 0x56524551
READ = 0x40047601
SYSDEV = Path("/sys/class/misc/vendor_storage/dev")
BOOT_FILES = tuple(Path(p) for p in (
    "/proc/cmdline", "/boot/armbianEnv.txt", "/boot/uEnv.txt",
    "/boot/extlinux/extlinux.conf", "/boot/boot.cmd", "/etc/network/interfaces"))
MAC_RE = r"(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}|[0-9a-fA-F]{12}"


def mac(raw):
    if not re.fullmatch(MAC_RE, raw):
        return None
    value = raw.replace(":", "").replace("-", "").upper()
    if value == "0" * 12 or int(value[:2], 16) & 1:
        return None
    return value


def serial(raw):
    raw = raw.rstrip(b"\0")
    return raw.decode("ascii") if re.fullmatch(rb"[A-Za-z0-9_.-]{1,64}", raw) else None


def read_field(fd, item):
    require(item in (SN, LAN), "仅支持 SN 和有线 MAC。")
    buf = bytearray(136)
    struct.pack_into("<IHH", buf, 0, MAGIC, item, 128)
    rc = fcntl.ioctl(fd, READ, buf, True)
    tag, got, size = struct.unpack_from("<IHH", buf)
    require(rc == 0 and (tag, got) == (MAGIC, item) and 0 < size < 128, "接口数据格式不兼容。")
    return bytes(buf[8:8+size])


def vendor_values():
    if not RK.is_char_device() or RK.is_symlink() or not SYSDEV.is_file():
        return None, None
    try:
        fd = os.open(RK, os.O_RDONLY | os.O_NOFOLLOW)
        try:
            dev = os.fstat(fd).st_rdev
            if f"{os.major(dev)}:{os.minor(dev)}" != SYSDEV.read_text().strip():
                return None, None
            try:
                sn = serial(read_field(fd, SN))
            except (OSError, RuntimeError):
                sn = None
            try:
                address = read_field(fd, LAN)
                # Single-port binary or ASCII encodings only. Never guess
                # which address belongs to this port in a multi-MAC blob.
                lan = mac(address.hex() if len(address) == 6 else address.decode("ascii"))
            except (OSError, RuntimeError, UnicodeError):
                lan = None
            return sn, lan
        finally:
            os.close(fd)
    except OSError:
        return None, None


def wired(require_route=True):
    routes = json.loads(subprocess.check_output(["ip", "-j", "-4", "route", "show", "default"]))
    ports = [p for p in NET.iterdir() if (p / "device").exists() and not (p / "wireless").exists()
             and (p / "type").read_text().strip() == "1"]
    if len(routes) == 1:
        ports = [p for p in ports if p.name == routes[0].get("dev")]
    else:
        require(not require_route and not routes, "请仅接入一个有线网口。")
    require(len(ports) == 1, "请检查默认路由与有线网口。")
    dev = ports[0]
    address = mac((dev / "address").read_text().strip())
    require(address, "未能确认有线网口的实际 MAC。")
    return dev, address


def optional(*cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL, timeout=8,
                                       env={"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C"}).strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def cloned(nic):
    uid = optional("nmcli", "-g", "GENERAL.CON-UUID", "device", "show", nic)
    if not re.fullmatch(r"[a-fA-F0-9-]{36}", uid):
        return None
    value = optional("nmcli", "--escape", "no", "-g", "802-3-ethernet.cloned-mac-address",
                     "connection", "show", "uuid", uid)
    return value if value in ("permanent", "preserve", "stable", "random") else mac(value)


def boot_settings():
    # Only show extracted MAC addresses. Kernel commands and network profiles
    # may contain unrelated secrets.
    pattern = re.compile(r"(?:^|[\s.=\"'])(?:eth\d*addr|eth\d*_?mac|mac(?:_?addr(?:ess)?)?|"
                         r"hwaddress\s+ether)\s*(?:=|\s)\s*[\"']?(" + MAC_RE + r")(?![a-f0-9:-])", re.I)
    for path in BOOT_FILES:
        if not path.is_file():
            continue
        for line in path.read_text(errors="replace").splitlines():
            for match in pattern.finditer(line.split("#", 1)[0]):
                value = mac(match.group(1))
                if value:
                    yield path, value


def show_rk(diagnose=False):
    dev, active = wired(False)
    sn, stored = vendor_values()
    dt_sn = DT / "serial-number"
    print("当前网口", dev.name, "   实际 MAC", active)
    print("设备树 SN", (serial(dt_sn.read_bytes()) if dt_sn.is_file() else None) or "不可读")
    print("厂商区 SN", sn or "不可读", "   厂商区 LAN MAC", stored or "不可读")
    if not stored:
        print("厂商区 MAC 未读出。请用选项 3 对照写号工具回读值，核查网口地址。")
    if stored and stored != active:
        print("警告：厂商区与实际 MAC 不同。请先查明覆盖来源，不要预装。")
    if not diagnose:
        return
    permanent = optional("ethtool", "-P", dev.name)
    print("驱动报告的永久 MAC", (mac(permanent.split()[-1]) if permanent else None) or "不可读")
    for name in ("mac-address", "local-mac-address"):
        path = dev / "device/of_node" / name
        if path.is_file():
            print("设备树", name, mac(path.read_bytes().hex()) or "未提供有效地址")
    policy = cloned(dev.name)
    print("NetworkManager 当前连接的克隆 MAC 设置", policy or "未指定或不可读")
    if policy and mac(policy):
        print("当前网络连接指定了固定 MAC，请检查是否由相同镜像复制而来。")
    if policy == "random":
        print("当前使用随机地址，不适合作为长期设备身份。")
    for path, address in boot_settings():
        print("可能的固定地址配置", path, address)
    expected = ask("可输入 RKDevInfoWriteTool 回读的 LAN MAC 进行核对，回车跳过")
    if expected:
        require(mac(expected) == active, "工具回读的 LAN MAC 与当前网口不符。请勿激活。")
        print("与当前网口相符。请在断电重启后再查一次，并核对主路由租约。")
    print("本机检查无法证明其他 OEC 的 MAC 唯一，请逐台比对。")


def identity_snapshot():
    dev, actual = wired()
    sn, stored = vendor_values()
    dt = DT / "serial-number"
    dt_sn = serial(dt.read_bytes()) if dt.is_file() else None
    require(not stored or stored == actual, "厂商区与实际 MAC 不同，停止安装。请用菜单 3 排查。")
    policy = cloned(dev.name)
    require(policy != "random", "NetworkManager 已启用随机 MAC，停止安装。")
    if policy and mac(policy):
        require(mac(policy) == actual, "连接指定的 MAC 与当前地址冲突，停止安装。")
        print("检测到连接指定了固定 MAC，请确保每台设备地址唯一。")
    return dev.name, actual, sn, stored, dt_sn


def install_identity(review=True):
    identity = identity_snapshot()
    dev, actual, sn, stored, dt_sn = identity
    if review:
        print("  厂商区 SN    ", sn or "不可读")
        print("  设备树 SN    ", dt_sn or "不可读（可能与厂商区来源不同）")
        print("  厂商区 MAC   ", stored or "不可读")
        print("  实际有线 MAC ", actual, f"({dev})")
        if not sn:
            print("无法从厂商区确认 SN，请对照写号工具回读记录，无法确认请退出。")
        if not consent("对照写号记录，确认 SN 和 MAC 都正确吗？"):
            print("未确认设备信息，已退出安装。")
            return None
    else:
        print("已跳过人工核对，保留网口与 MAC 冲突检查。")
    return identity


# Keep the privileged menu private. Ordinary users follow the host's sudo policy.
OEC_COMMAND = b"""#!/bin/sh
if [ "$(/usr/bin/id -u)" = 0 ]; then
    exec /usr/local/bin/ty-oec "$@"
fi
exec /usr/bin/sudo -- /usr/local/bin/ty-oec "$@"
"""


def save_menu():
    # --start is only used by the verified, temporary launcher.
    path = Path(__file__)
    require(path.parent == BIN and path.name.startswith(".ty-oec.") and not path.is_symlink(),
            "请通过一键脚本启动。")
    command = BIN / "oec"
    other = shutil.which("oec")
    require(not other or Path(other) == command, f"已有同名命令 {other}，已停止安装。")
    menu = BIN / "ty-oec"
    if command.exists() or command.is_symlink():
        require(not command.is_symlink() and command.is_file()
                and command.stat().st_uid == os.geteuid()
                and command.stat().st_mode & 0o7777 == 0o755
                and command.stat().st_size == len(OEC_COMMAND)
                and command.read_bytes() == OEC_COMMAND,
                "已有其他 oec 文件，已停止安装，未覆盖。")
        os.replace(path, menu)
    else:
        # Publish only a complete wrapper and never clobber another command.
        with tempfile.TemporaryDirectory(dir=BIN) as tmp:
            staged = Path(tmp) / "oec"
            staged.write_bytes(OEC_COMMAND)
            staged.chmod(0o755)
            os.link(staged, command)
            try:
                os.replace(path, menu)
            except BaseException:
                if command.samefile(staged):
                    command.unlink()
                raise
    print("以后输入 oec 打开维护菜单。")



def disk_summary():
    total, used, free = shutil.disk_usage("/")
    percent = used * 100 // total
    return f"根分区已用 {percent}%  剩余 {free / (1 << 30):.1f} GiB", percent >= 80


def space_report():
    summary, warning = disk_summary()
    print(summary)
    if warning:
        print(paint("空间预警，请先检查旧备份和日志。", "1;33"))


def diagnose():
    status()
    space_report()
    try:
        dev, code, sn, stored, tree = identity_snapshot()
        print("网口", dev, code, "  SN", sn or tree or "未读出")
        if not stored or not sn or (tree and tree != sn):
            print("[复核] 对照写号工具核对 SN 和 LAN MAC，选 3 检查固定地址。")
        else:
            print("[通过] 厂商区 MAC 与当前网口一致。")
    except (RuntimeError, OSError) as exc:
        print("[异常] 网口或设备身份", exc)
    if (UPDATE / "pending.json").exists():
        print("[异常] 有未完成的升级，先恢复再操作。")
    if (BOOT / "factory.pending").exists():
        print("[异常] 上次封装未完成。")
    if (EXEC / "ty-gateway-update").is_file() and b"probe-health" in (EXEC / "ty-gateway-update").read_bytes():
        run(EXEC / "ty-gateway-update", "probe-health")
    else:
        print("请确认本地管理页可登录，升级到 1.0.3 后可检查 DNS、DHCP 和 Cloud。")
    profile = Path("/etc/profile.d/80-systemd-osc-context.sh")
    if profile.is_file() and "Neutered" in profile.read_text(errors="replace").splitlines():
        print("[复核] 登录脚本含独立 Neutered 行，请选 12 检查修复。")


def restore_previous():
    existing()
    state = UPDATE / "current.json"
    require(not (UPDATE / "pending.json").exists(), "存在未完成的升级，先恢复。")
    require(state.is_file() and not state.is_symlink(), "没有升级记录。")
    record = json.loads(state.read_bytes())
    require(record.get("backup_dir"), "没有可恢复的升级备份。")
    previous = (record.get("previous") or {}).get("version") or "首次升级前的版本"
    print("当前版本", installed(), "  将恢复到", previous, "  保留设备身份、网络设置和 DAE。")
    if ask("确认回滚请输入 ROLLBACK，其他输入返回") == "ROLLBACK":
        run(EXEC / "ty-gateway-update", "rollback")
        print("回滚完成，请选 1 复核版本并测试联网。")


def repair_profile():
    path = Path("/etc/profile.d/80-systemd-osc-context.sh")
    require(path.is_file() and path.resolve() == path and path.stat().st_uid == 0
            and path.stat().st_nlink == 1 and path.stat().st_size < 65536
            and not path.stat().st_mode & 0o022, "登录脚本不存在或权限异常，不修改。")
    data = path.read_bytes()
    lines = data.splitlines(keepends=True)
    require(len(lines) >= 2 and lines[1].strip() == b"Neutered",
            "第 2 行不是独立的 Neutered 标记，未修改。请核对系统软件包。")
    if not consent("备份原脚本并只注释第 2 行 Neutered，继续吗？"):
        return
    backup = path.with_suffix(".sh.ty-backup")
    with backup.open("xb") as fp:
        fp.write(data)
        fp.flush()
        os.fsync(fp.fileno())
    lines[1] = b"# " + lines[1]
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as fp:
        temp = Path(fp.name)
        fp.write(b"".join(lines))
    try:
        run("/bin/bash", "-n", temp)
        require(path.read_bytes() == data, "脚本已变化，未修改。")
        shutil.copystat(path, temp)
        os.chown(temp, 0, path.stat().st_gid)
        os.replace(temp, path)
        print("已备份到", backup, "请重新登录检查。")
    finally:
        temp.unlink(missing_ok=True)


def refresh_menu():
    pin = ask("粘贴私有仓库教程中的新版菜单 SHA-256，回车取消")
    if not pin:
        return
    require(re.fullmatch("[a-f0-9]{64}", pin), "摘要格式无效。")
    with tempfile.TemporaryDirectory() as folder:
        target = Path(folder) / "menu.sh"
        for base in (R2 + "/dist/v1", "https://raw.githubusercontent.com/" + RELEASE_REPO + "/main"):
            result = subprocess.run([*CURL, "--max-time", "35", "--max-filesize", "1048576",
                                     base + "/menu/" + pin + ".sh", "-o", target])
            if result.returncode == 0:
                require(digest(target) == pin, "菜单校验失败，已停止。")
                run("/bin/bash", target)
                raise SystemExit(0)
            require(result.returncode in NETWORK_ERRORS, "下载失败，已停止。")
        raise RuntimeError("两个下载源均不可用。")


MENU_SECTIONS = (
    ("设备与诊断", "1;36", (
        (1, "版本与服务状态"), (2, "只读核对 SN 和 MAC"),
        (3, "排查固定 MAC"), (5, "整机诊断与空间检查"),
        (7, "交付前检查，不反激活"), (12, "时区与登录脚本"),
    )),
    ("安装与维护", "1;32", (
        (4, "新机安装向导"), (6, "恢复上一版本"),
        (9, "切换 DAE 版本"), (10, "重试初始化规则和节点"),
        (11, "升级 TY，保留身份"), (14, "仅更新维护菜单"),
    )),
    ("谨慎操作  会清理设备数据", "1;31", (
        (8, "清理至待激活并关机"), (13, "卸载 TY 与配套 DAE，保留 Armbian"),
    )),
)


def cells(text):
    # Labels contain only ASCII, Han characters and full-width punctuation.
    # Measure before adding ANSI escapes. Python's ljust counts codepoints.
    return sum(1 if ch.isascii() else 2 for ch in text)


def menu_width():
    return max(24, min(74, shutil.get_terminal_size().columns - 4))


def divider(width, heading="", style=None):
    rule = "-" if os.environ.get("TERM") == "dumb" else "─"
    prefix = heading + "  " if heading else ""
    return paint(prefix + rule * max(0, width - cells(prefix)), style)


def option(key, label, style, width):
    # Keep continuation lines under the label on narrow phone terminals.
    if cells(label) + 6 > width:
        split = "，" if "，" in label else "（"
        label = label.replace(split, "，\n        " if split == "，" else "\n        （", 1)
    return paint(f"[{key:2}]", style) + "  " + label


def choose(title, options, back="返回"):
    width = menu_width()
    print("\n  " + divider(width, title, "1;32"))
    for number, label in enumerate(options, 1):
        print("  " + option(number, label, "1;32", width))
    print("  " + option(0, back, "1", width))
    return ask("  请选择")


def render_menu(version=None, identity=None):
    width = menu_width()
    title = "TY Gateway  /  小魔盒管理中心" if width >= 29 else "小魔盒管理中心"
    lines = [""]

    def line(text):
        lines.append("  " + text)

    def pair(left, right, left_style, right_style):
        gap = width - cells(left) - cells(right)
        if gap < 3:
            line(paint(left, left_style))
            line(paint(right, right_style))
        else:
            line(paint(left, left_style) + " " * gap + paint(right, right_style))

    if version is None:
        line(paint(title, "1;36"))
    else:
        pair(title, "TY " + version, "1;36", "1")
        space, warning = disk_summary()
        pair("设备身份 " + ("已保存" if identity else "未保存"), space,
             "32" if identity else "33", "1;33" if warning else None)
        if warning:
            line(paint("空间预警，请检查备份和日志。", "1;33"))

    for heading, style, entries in MENU_SECTIONS:
        lines.append("")
        line(divider(width, heading, style))
        pitch = width // 2
        two_columns = all(6 + cells(label) + 3 <= pitch for _, label in entries)
        row = ""
        for index, (key, label) in enumerate(entries):
            item = option(key, label, style, width)
            if two_columns and index % 2 == 0 and index + 1 < len(entries):
                row = item + " " * (pitch - 6 - cells(label))
            else:
                line(row + item)
                row = ""

    line(divider(width))
    line(option(0, "退出", "1", width))
    return "\n".join(lines)


def dispatch(choice):
    if choice == "1":
        status()
        return
    if choice == "5":
        diagnose()
        return
    if choice in ("2", "3"):
        show_rk(choice == "3")
        return
    if FACTORY_HOLD.exists() and not (BOOT / "factory.pending").exists():
        raise RuntimeError("本机封装完成，请关机后交付。")
    if (BOOT / "factory.pending").exists():
        require(choice in ("7", "8"), "设备正在封装。请检查状态，完成后关机。")
        if choice == "8" and digest(BIN / "ty-factory-reset") == CURRENT_FACTORY:
            print("封装已中断。请管理员核对后台待激活状态后，直连运行 sudo ty-factory-reset --admin-recovery。")
            return
    if choice == "4":
        install()
    elif choice == "6":
        restore_previous()
    elif choice in ("7", "8"):
        handoff(choice == "7")
        if choice == "7":
            print("本机封装条件检查通过。请用 5 核对联网情况，再确认订阅、方案和写号记录。")
    elif choice == "9":
        switch()
    elif choice == "10":
        existing()
        run("/usr/bin/python3", "-I", EXEC / "ty-gateway-prepare", "--timeout", "180")
    elif choice == "11":
        upgrade()
    elif choice == "12":
        setting = choose("时区与登录脚本", ("设置中国时区", "检查登录报错 Neutered"))
        if setting == "1" and consent("将系统时区设为 Asia/Shanghai"):
            run("timedatectl", "set-timezone", "Asia/Shanghai")
        elif setting == "2":
            repair_profile()
    elif choice == "13":
        existing()
        tool = BIN / "ty-factory-reset"
        require(digest(tool) == CURRENT_FACTORY, "请先安装与菜单匹配的新版 TY 封装工具。")
        print("仅限本人控制的标准预装测试机。先备份，恢复主路由 DHCP，使用有线直连。")
        if consent("将撤销设备身份、清空本地数据并删除 TY 与 DAE，继续吗？"):
            run("/usr/bin/python3", "-I", tool, "--uninstall")
            raise SystemExit(0)
    elif choice == "14":
        require(has_ty(), "新机请从私有仓库安装入口启动。")
        refresh_menu()
    else:
        print("请输入菜单中的数字。")


def main():
    if sys.argv[1:] == ["--help"]:
        print(render_menu())
        return
    start = sys.argv[1:] == ["--start"]
    require((start or len(sys.argv) == 1) and os.geteuid() == 0 and platform.machine() in ("aarch64", "arm64"),
            "请在 ARM64 OEC 上执行 oec。")
    require(sys.stdin.isatty() and sys.stdout.isatty(), "请在交互式终端运行。")
    os.umask(0o077)
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    if start:
        state = BOOT / "state"
        retry = state.is_file() and state.read_text().strip() == "in-progress"
        if (not FACTORY_HOLD.exists() and not (BOOT / "factory.pending").exists()
                and not (AGENT / "credentials.json").exists() and (retry or not has_ty())):
            if install(on_confirm=save_menu) != "menu":
                return
        save_menu()
    while True:
        print(render_menu(installed(), (AGENT / "credentials.json").is_file()))
        choice = ask(paint("  选择操作", "1;36"))
        if choice == "0":
            return
        try:
            if choice == "7":
                diagnose()
            dispatch(choice)
        except subprocess.CalledProcessError as error:
            if error.returncode == 3 and choice == "10":
                print("软件已装，初始化尚未完成。核对 MAC、订阅和 Cloud 后选 10。")
            else:
                print(f"操作未完成，退出码 {error.returncode}。请检查上方提示。")
        except RuntimeError as error:
            print(error)
        except (OSError, ValueError, KeyError, TypeError, tarfile.TarError, subprocess.TimeoutExpired) as error:
            print(f"操作未完成，{type(error).__name__}。请检查设备、驱动及本机状态。")


if __name__ == "__main__":
    try:
        main()
    except (EOFError, KeyboardInterrupt):
        sys.exit(1)
    except RuntimeError as error:
        sys.exit(str(error))
    except (OSError, ValueError, KeyError, TypeError, tarfile.TarError, subprocess.SubprocessError) as error:
        sys.exit(f"安装未完成，{type(error).__name__}。请检查上方提示、网络和设备状态。")
TY_OEC_MENU_EOF
    echo '82f8924cc89582e5aca7a31fd4b52456fd93fc06c0223b999724e6970c463163  '"$file" | sha256sum --check --status
    /usr/bin/python3 -I "$file" --help >/dev/null
    chmod 0700 "$file"
    /usr/bin/python3 -I "$file" --start </dev/tty
}
install_ty_oec_menu
