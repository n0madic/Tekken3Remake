#!/bin/sh
# Netplay end to end on one machine: two headless games, one hosting on localhost and one joining
# it, play VS MODE from the same pad script (each its own player's column) for FRAMES session
# frames, then their session logs (NetLog) are compared: one configuration, the same pads of both
# players on every frame, the same state digest at every checkpoint. Last the host's log is played
# again offline (`--net-replay`), which must reproduce every checkpoint.
#
#   tools/remake/net_smoke.sh
#
# FRAMES (default 1800), PORT (31399), OUT (a new temporary folder: the logs, pad script and the
# games' output), GODOT as for run_tests.sh. Needs a converted game (remake/imported). The games
# run with `--fresh`: they read and write no memory card, and change no setting.
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PROJECT="$ROOT/remake"
if [ -z "${GODOT:-}" ]; then
	if [ -x /Applications/Godot.app/Contents/MacOS/Godot ]; then
		GODOT=/Applications/Godot.app/Contents/MacOS/Godot
	else
		GODOT=godot
	fi
fi
FRAMES=${FRAMES:-1800}
PORT=${PORT:-31399}
OUT=${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/net_smoke.XXXXXX")}
mkdir -p "$OUT"

if [ ! -f "$PROJECT/imported/manifest.json" ]; then
	echo "net_smoke: no converted game in $PROJECT/imported" >&2
	exit 2
fi

# The pad script: each line holds both players' words for a few frames; no Start or Select (no
# pause, no soft reset by chance), so the players pick their fighters and fight.
python3 - "$OUT/pads.txt" "$FRAMES" <<'EOF'
import random
import sys

path, frames = sys.argv[1], int(sys.argv[2])
rng = random.Random(7)
mask = 0xFFFF & ~(0x800 | 0x100)
with open(path, "w") as f:
	total = 0
	while total < frames * 2:
		steps = rng.randint(1, 8)
		f.write("%d %x %x\n" % (steps, rng.getrandbits(16) & mask, rng.getrandbits(16) & mask))
		total += steps
EOF

run() {
	"$GODOT" --headless --path "$PROJECT" -- --fresh --net-frames="$FRAMES" --pads="$OUT/pads.txt" "$@"
}

run --host="$PORT" --net-log="$OUT/host.bin" >"$OUT/host.out" 2>&1 &
HOST=$!
sleep 1
run --join="127.0.0.1:$PORT" --net-log="$OUT/client.bin" >"$OUT/client.out" 2>&1 &
CLIENT=$!
status=0
wait "$HOST" || status=$?
wait "$CLIENT" || status=$?
if [ "$status" != 0 ]; then
	echo "net_smoke: a game failed (exit $status); see $OUT/host.out and $OUT/client.out" >&2
	exit 1
fi

python3 - "$OUT/host.bin" "$OUT/client.bin" "$FRAMES" <<'EOF'
import struct
import sys

END_REASONS = ["NONE", "NORMAL", "QUIT", "LOST", "DESYNC", "INCOMPATIBLE", "PROTOCOL", "FAILED"]


def read_log(path):
	data = open(path, "rb").read()
	at = 0

	def take(fmt):
		nonlocal at
		values = struct.unpack_from("<" + fmt, data, at)
		at += struct.calcsize("<" + fmt)
		return values

	def blob():
		(size,) = take("I")
		return take("%ds" % size)[0]

	magic, version, protocol = take("IHH")
	if magic != 0x4C4E3354:
		sys.exit("net_smoke: %s is no session log" % path)
	log = {"source": blob(), "sim": blob()}
	log["seed"], log["rules"], log["english"] = take("IIB")
	log["progress"] = blob()
	log["local"], log["delay"] = take("BB")
	(frames,) = take("I")
	log["pads"] = take("%dI" % (frames * 2))
	(count,) = take("I")
	pairs = take("%dq" % (count * 2))
	log["checkpoints"] = dict(zip(pairs[0::2], pairs[1::2]))
	(log["end"],) = take("B")
	log["detail"] = blob().decode("utf-8", "replace")
	return log


host, client, frames = read_log(sys.argv[1]), read_log(sys.argv[2]), int(sys.argv[3])
problems = []
for key in ["source", "sim", "seed", "rules", "english", "progress", "delay"]:
	if host[key] != client[key]:
		problems.append("the sides' %s differ" % key)
if (host["local"], client["local"]) != (0, 1):
	problems.append("the sides are players %d and %d" % (host["local"] + 1, client["local"] + 1))
common = min(len(host["pads"]), len(client["pads"])) // 2
for name, log in [("host", host), ("client", client)]:
	print("net_smoke: %s: %d frames, %d checkpoints, end %s %s" % (name, len(log["pads"]) // 2,
		len(log["checkpoints"]), END_REASONS[log["end"]], log["detail"]))
	if len(log["pads"]) // 2 < frames - 2 * host["delay"]:
		problems.append("the %s played %d frames of %d" % (name, len(log["pads"]) // 2, frames))
for f in range(common):
	if host["pads"][2 * f:2 * f + 2] != client["pads"][2 * f:2 * f + 2]:
		problems.append("the pads differ at frame %d" % f)
		break
shared = sorted(set(host["checkpoints"]) & set(client["checkpoints"]))
for f in shared:
	if host["checkpoints"][f] != client["checkpoints"][f]:
		problems.append("the state digests differ at frame %d" % f)
		break
if not shared:
	problems.append("no checkpoint in common")
print("net_smoke: delay %d, %d frames and %d checkpoints compared" % (host["delay"], common, len(shared)))
if problems:
	sys.exit("net_smoke: " + "; ".join(problems))
EOF

"$GODOT" --headless --path "$PROJECT" -- --fresh --net-replay="$OUT/host.bin" >"$OUT/replay.out" 2>&1 || true
if ! grep -q "every checkpoint matched" "$OUT/replay.out"; then
	echo "net_smoke: the host's log does not replay; see $OUT/replay.out" >&2
	exit 1
fi
echo "net_smoke: ok ($OUT)"
