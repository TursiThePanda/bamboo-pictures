"""Turns the wheel through KWin, as a real mouse does. Events made by QtTest say that they come from a mouse; those of KWin
came from a "touchpad", and only this test sees the difference. Usage: wheel.py (inside of the KWin that the test runs in)"""
import os, socket, struct, time

s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))


def text(t):
    b = t.encode() + b"\0"
    return struct.pack("<I", len(b)) + b + b"\0" * (-len(b) % 4)


def send(obj, op, body=b""):
    s.sendall(struct.pack("<II", obj, (8 + len(body)) << 16 | op) + body)


def fixed(v):
    return struct.pack("<i", int(v * 256))


send(1, 1, struct.pack("<I", 2))  # get_registry
send(1, 0, struct.pack("<I", 3))  # sync
data, found, done = b"", None, False
while not done:
    data += s.recv(65536)
    while len(data) >= 8:
        obj, head = struct.unpack("<II", data[:8])
        size = head >> 16
        if len(data) < size:
            break
        body, data = data[8:size], data[size:]
        if obj == 2 and head & 0xFFFF == 0:
            name, n = struct.unpack("<II", body[:8])
            if body[8:8 + n - 1] == b"org_kde_kwin_fake_input":
                found = name
        elif obj == 3:
            done = True
if found is None:
    raise SystemExit("KWin offers no fake input")
send(2, 0, struct.pack("<I", found) + text("org_kde_kwin_fake_input") + struct.pack("<II", 4, 4))
send(4, 0, text("wheel test") + text("test"))
time.sleep(4)
send(4, 9, fixed(800) + fixed(400))  # the pointer over the pictures
time.sleep(0.5)
for stroke in range(2):
    for notch in range(6):
        send(4, 3, struct.pack("<I", 0) + fixed(10))  # KWin gives 10 for a notch when nothing tells the steps
        time.sleep(0.04)
    time.sleep(1.5)
