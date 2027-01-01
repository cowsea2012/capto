"""Exercise only the synthetic portable directory on an ephemeral Windows Actions VM."""
import ctypes as c
from ctypes import wintypes as w
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import subprocess
import threading
import time

if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_OS") != "Windows":
    raise SystemExit("Requires an isolated Windows Actions runner")
version = os.environ.get("BUILD_VERSION", "0.1.16").strip()
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or version == "0.0.0":
    raise SystemExit(f"Invalid BUILD_VERSION: {version!r}")
major, minor, patch = map(int, version.split("."))
prev_version = f"{major}.{minor}.{patch - 1}" if patch > 0 else f"{major}.{minor - 1}.0" if minor > 0 else "0.0.0"
base = Path("unpack").resolve()
release = Path(f"build/windows-gpui/{version}/releases")
metadata = base / "current/sq.version"
data = base / "Data"
if data.exists() or not (base / ".portable").is_file():
    raise SystemExit("Expected a fresh portable fixture")
user = c.WinDLL("user32", use_last_error=True)
user.GetWindowThreadProcessId.argtypes = [w.HWND, c.POINTER(w.DWORD)]
user.GetDlgItem.argtypes = [w.HWND, c.c_int]
user.GetDlgItem.restype = w.HWND
user.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
user.GetWindowTextW.argtypes = [w.HWND, w.LPWSTR, c.c_int]
user.IsWindowVisible.argtypes = [w.HWND]
user.GetClassNameW.argtypes = [w.HWND, w.LPWSTR, c.c_int]
kernel = c.WinDLL("kernel32")
kernel.OpenProcess.argtypes = [w.DWORD, w.BOOL, w.DWORD]
kernel.OpenProcess.restype = w.HANDLE
kernel.QueryFullProcessImageNameW.argtypes = [w.HANDLE,w.DWORD,w.LPWSTR,c.POINTER(w.DWORD)]
kernel.CloseHandle.argtypes = [w.HANDLE]

def process(hwnd):
    pid = w.DWORD()
    user.GetWindowThreadProcessId(hwnd, c.byref(pid))
    handle = kernel.OpenProcess(0x1000, False, pid)
    if handle:
        try:
            path = c.create_unicode_buffer(32768)
            n = w.DWORD(len(path))
            if kernel.QueryFullProcessImageNameW(handle, 0, path, c.byref(n)):
                return Path(path.value), pid.value
        finally:
            kernel.CloseHandle(handle)
    return None, None

def windows():
    found = []
    @c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
    def collect(hwnd,_):
        if user.IsWindowVisible(hwnd):
            path, pid = process(hwnd)
            if path in (base/"current/Capto.exe",base/"current/Capto.Editor.exe"):
                title,kind = c.create_unicode_buffer(128),c.create_unicode_buffer(128)
                user.GetWindowTextW(hwnd,title,128)
                user.GetClassNameW(hwnd,kind,128)
                found.append((hwnd,pid,path.name,title.value,kind.value))
        return True
    user.EnumWindows(collect,0)
    return found

def wait_for(predicate,timeout=30):
    deadline=time.monotonic()+timeout
    while time.monotonic()<deadline:
        for item in windows():
            if predicate(*item):
                print(item,flush=True)
                return item
        time.sleep(.4)
    for file in base.rglob("*.log"):
        print(file,file.read_bytes()[-3000:],flush=True)
    print(metadata.read_text(),flush=True)
    raise RuntimeError(f"Expected window missing: {windows()}")

def editor(hwnd,pid,name,title,kind):
    return name.lower()=="capto.editor.exe" and title.startswith("Capto")

def confirm(hwnd,pid,name,title,kind):
    return name.lower()=="capto.exe" and title=="Capto" and kind=="#32770" and user.GetDlgItem(hwnd,6)

# Keep the delivery ZIP untouched. Only the fixture's version marker is lowered.
original=metadata.read_bytes()
target_tag=f"<version>{version}</version>".encode()
prev_tag=f"<version>{prev_version}</version>".encode()
assert target_tag in original
metadata.write_bytes(original.replace(target_tag,prev_tag))
data.mkdir()
(data/"sentinel").write_bytes(b"keep")
(data/"GPUI").mkdir()
(data/"GPUI/capture.json").write_text(json.dumps({"keys":["Ctrl+Shift+J",""],"folder":None,"no_shadow":False}))
def shortcut_free():
    if user.RegisterHotKey(None, 301, 6, ord("J")):
        assert user.UnregisterHotKey(None,301)
        return True
    assert c.get_last_error()==1409, c.get_last_error()
    return False
assert shortcut_free()
feed=release/"releases.win.json"
assets={feed.name:feed}
for asset in json.loads(feed.read_text(encoding="utf-8-sig"))["Assets"]:
    name=asset["FileName"]
    assert name==Path(name).name and name.endswith(".nupkg")
    assets[name]=release/name
manifest=json.dumps({k:hashlib.sha256(p.read_bytes()).hexdigest() for k,p in assets.items()}).encode()

class Source(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name=self.path[1:]
        if name=="capto-manifest.json":
            blob=manifest
        elif name in assets:
            blob=assets[name].read_bytes()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Length",str(len(blob)))
        self.end_headers()
        self.wfile.write(blob)

with http.server.ThreadingHTTPServer(("127.0.0.1",0),Source) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    config={"sourceUrl":f"http://127.0.0.1:{server.server_port}","localUnsignedTest":True}
    (data/"update-settings.json").write_text(json.dumps(config))
    os.environ["CAPTO_TEST_TRACE"]="1"
    check=subprocess.run([base/"current/Capto.exe","--check-update-source"],capture_output=True,timeout=25)
    print("Fixture preflight",check.returncode,check.stdout,check.stderr,flush=True)
    print(metadata.read_text(),feed.read_text(),flush=True)
    subprocess.Popen([base/"Capto.exe"])
    first=wait_for(editor)
    prompt=wait_for(confirm)
    # Restart into the unmodified production host with its embedded trust settings.
    (data/"update-settings.json").unlink()
    assert user.PostMessageW(user.GetDlgItem(prompt[0],6),0xF5,0,0)
    second=wait_for(lambda h,p,*rest:p!=first[1] and editor(h,p,*rest),90)
    assert target_tag in metadata.read_bytes()
    assert (data/"sentinel").read_bytes()==b"keep"
    print("Local update applied and restarted with Data intact",flush=True)
    time.sleep(4)
    assert user.PostMessageW(second[0],0x10,0,0)
    time.sleep(2)
    assert not any(editor(*item) for item in windows())
    assert not shortcut_free(), "Hidden application failed to register Ctrl+Shift+J"
    print("Global shortcut registered while editor hidden",flush=True)
    subprocess.Popen([base/"Capto.exe"])
    again=wait_for(editor)
    assert again[1]==second[1]
    print("Tray hide / single-instance restore passed",flush=True)
    print((data/"update-test.log").read_text(),flush=True)
    server.shutdown()
