class_name NetTransport
extends RefCounted
## A connection to one peer that carries netplay packets (NetProtocol): a reliable ordered channel
## for the handshake and an unreliable unsequenced one for the input stream. NetSession is written
## against this class only; EnetTransport is the real one, tests use LoopbackTransport. Nothing
## blocks: the owner calls `poll()` once per tick.

enum State { CONNECTING, CONNECTED, CLOSED, FAILED }

var state := State.CONNECTING
## Why the transport FAILED (or closed by itself), for the status line; "" otherwise.
var error_text := ""
var send_errors := 0                        ## packets the transport could not hand to the network


## Queues a packet that arrives once and in order with the other reliable ones.
func send_reliable(_bytes: PackedByteArray) -> void:
	pass


## Sends a packet that may be lost, duplicated or overtaken.
func send_unreliable(_bytes: PackedByteArray) -> void:
	pass


## Shuttles packets and connection events; returns the packets received since the last call, in
## arrival order. Also updates `state`.
func poll() -> Array[PackedByteArray]:
	return []


## The datagrams the socket sent and received in the last `span_ms` milliseconds (the transport's
## own too, such as acknowledgements), as (sent, received); (−1, −1) when it does not count them.
func datagrams_within(_span_ms: int) -> Vector2i:
	return Vector2i(-1, -1)


## The packets held back before they reach the socket (a development delay); 0 for most.
func held_packets() -> int:
	return 0


## Disconnects (after the packets already queued, where the transport can) and stops receiving.
func close() -> void:
	if state == State.CONNECTING or state == State.CONNECTED:
		state = State.CLOSED
