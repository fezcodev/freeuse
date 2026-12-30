# A server namespace behind a shaped veth link: client 10.77.0.1, server 10.77.0.2. BASE, GZIP and SLOTS are checkouts.
B="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; T=$(mktemp -d); export PAYLOADS=$T/payloads; NODE=$(command -v node)
$NODE -e 'process.stdout.write(require("crypto").randomBytes(24).toString("hex"))' > $B/token; $NODE $B/gen.mjs $PAYLOADS; ls -l $PAYLOADS | awk '{print $5, $9}'
sudo modprobe sch_netem || { sudo apt-get update -qq; sudo apt-get install -y -qq linux-modules-extra-$(uname -r) >/dev/null; sudo modprobe sch_netem; }
sudo ip netns add fus; sudo ip link add fuc type veth peer name fuss; sudo ip link set fuss netns fus; sudo ip addr add 10.77.0.1/24 dev fuc; sudo ip link set fuc up
sudo ip -n fus addr add 10.77.0.2/24 dev fuss; sudo ip -n fus link set fuss up; sudo ip -n fus link set lo up
inns() { sudo ip netns exec fus sudo -u "$USER" env "$@"; }
link() { sudo ip netns exec fus tc qdisc replace dev fuss root netem "$@" limit 20000; }
nolink() { sudo ip netns exec fus tc qdisc del dev fuss root 2>/dev/null || true; }
mkdir -p $T/home; $NODE $B/fakehost.mjs $T/s $PAYLOADS & sleep 1
serve() { printf '{"apps":{"engine":"off"},"tabs":{"engine":"open-browser-use","browser":"brave"},"host":"0.0.0.0","port":%s,"tokenFile":"%s/token","obuSocket":"%s/s"%s}' $1 $B $T "$3" > $T/$1.json; inns HOME=$T/home $NODE $2/bin/freeuse.mjs serve --config $T/$1.json 2>$T/$1.log & }
