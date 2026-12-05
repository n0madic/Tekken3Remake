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


## Disconnects (after the packets already queued, where the transport can) and stops receiving.
func close() -> void:
	if state == State.CONNECTING or state == State.CONNECTED:
		state = State.CLOSED
