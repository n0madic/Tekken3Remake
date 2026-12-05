class_name UpnpMapper
extends RefCounted
## The host's UDP port forwarded on the router by UPnP, so that a player on the internet can join
## without a manual port forwarding: the gateway's discovery and the mapping in a Thread (UPNP's
## calls block for seconds), the router's external address for the status line, and the mapping's
## removal when hosting ends. A failure is not fatal: the host still waits on its port, and the
## status tells the player to forward it by hand. The mapping is leased for LEASE_S seconds so
## that a crashed game leaves none behind for long (routers that take only permanent leases get
## one).

enum State { IDLE, WORKING, MAPPED, FAILED }

const DESCRIPTION := "Tekken 3 Remake"
const PROTOCOL := "UDP"
const DISCOVER_TIMEOUT_MS := 2000
const DISCOVER_TTL := 2
const LEASE_S := 4 * 3600

var state := State.IDLE
var port := 0
var external_address := ""
var error_text := ""                    ## for the log: why the mapping failed
var _thread: Thread
var _upnp: UPNP
var _closing := false                   ## closed while the Thread works: its mapping is removed when it ends


## Starts mapping `p` (an earlier mapping is removed first, waiting for its Thread).
func open(p: int) -> void:
	close(true)
	port = p
	state = State.WORKING
	external_address = ""
	error_text = ""
	_thread = Thread.new()
	_thread.start(_map.bind(p))


## Collects the Thread's result once it has finished; call it every frame.
func poll() -> void:
	if _thread != null and not _thread.is_alive():
		_collect()
		if _closing:
			close()


## Waits for the Thread and takes its result.
func _collect() -> void:
	var result: Dictionary = _thread.wait_to_finish()
	_thread = null
	if result.has("error"):
		state = State.FAILED
		error_text = str(result["error"])
		Log.warning("UPnP: port %d not forwarded: %s" % [port, error_text])
		return
	_upnp = result["upnp"] as UPNP
	external_address = str(result["address"])
	if _closing:
		return
	state = State.MAPPED
	Log.info("UPnP: UDP port %d forwarded, external address %s" % [port, external_address])


## Removes the mapping. A discovery still running is left to end (`poll` removes its mapping then)
## unless `wait` (at most DISCOVER_TIMEOUT_MS and the router's answers: the application ends).
func close(wait := false) -> void:
	state = State.IDLE
	if _thread != null:
		if not wait and _thread.is_alive():
			_closing = true
			return
		_collect()
	_closing = false
	if _upnp != null:
		var err := _upnp.delete_port_mapping(port, PROTOCOL)
		if err != UPNP.UPNP_RESULT_SUCCESS:
			Log.warning("UPnP: removing the mapping of port %d failed (%d)" % [port, err])
		_upnp = null
	state = State.IDLE


## The Thread's work: the gateway, the mapping, the external address ({"upnp", "address"}), or
## {"error"}.
static func _map(p: int) -> Dictionary:
	var upnp := UPNP.new()
	var err := upnp.discover(DISCOVER_TIMEOUT_MS, DISCOVER_TTL)
	if err != UPNP.UPNP_RESULT_SUCCESS:
		return {"error": "discovery failed (%d)" % err}
	var gateway := upnp.get_gateway()
	if gateway == null or not gateway.is_valid_gateway():
		return {"error": "no internet gateway found"}
	err = upnp.add_port_mapping(p, p, DESCRIPTION, PROTOCOL, LEASE_S)
	if err == UPNP.UPNP_RESULT_ONLY_PERMANENT_LEASE_SUPPORTED:
		err = upnp.add_port_mapping(p, p, DESCRIPTION, PROTOCOL, 0)
	if err != UPNP.UPNP_RESULT_SUCCESS:
		return {"error": "the gateway refused the mapping (%d)" % err}
	return {"upnp": upnp, "address": upnp.query_external_address()}
