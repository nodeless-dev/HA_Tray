# WebSocket memory probe

This isolated test uses a local mock server and synthetic credentials. It does not access the configured Home Assistant instance or app preferences. The server accepts the Home Assistant authentication and subscription exchange, then closes each connection to exercise reconnection cleanup.

In separate terminals, from the repository root:

```sh
python3 Tests/Performance/websocket_server.py 18766
swiftc -O -parse-as-library Sources/HomeAssistantCore/*.swift Tests/Performance/WebSocketMemoryProbe.swift -o /tmp/ha-websocket-memory-probe
/tmp/ha-websocket-memory-probe 18766 1000
```

The probe confirms that every connection was established, prints its PID, and remains alive for two minutes. Run `footprint <PID>` to inspect its physical footprint. Stop the server with Ctrl-C. This measures repeated disconnections, not idle memory, production traffic, TLS, proxies, or responsiveness.

To check the real WebSocket producer under a burst, start the same server with `--burst` and run the separate probe:

```sh
python3 Tests/Performance/websocket_server.py 18766 --burst
swiftc -O -parse-as-library Sources/HomeAssistantCore/*.swift Tests/Performance/WebSocketBurstProbe.swift -o /tmp/ha-websocket-burst-probe
/tmp/ha-websocket-burst-probe 18766
```

The burst test checks the bounded stream and its resynchronization signal; it does not exercise the app's REST refresh or interface.

To verify that cancelling a Network.framework connection wakes a pending read, start the server in another terminal with `python3 Tests/Performance/websocket_server.py 18772 --stall`, then run:

```sh
swiftc -swift-version 6 -O -parse-as-library Tests/Performance/NetworkCancellationProbe.swift -o /tmp/ha-network-cancellation-probe
/tmp/ha-network-cancellation-probe 18772 100
```

The server sends the greeting and stalls. The probe verifies the greeting, cancels each connection with a read outstanding, and fails if the callback does not complete within two seconds. It exercises direct `NWConnection.cancel()`, not Swift task cancellation or the app's reconnection logic.

The async transport has a separate integration probe. Compile it with the actual core sources:

```sh
swiftc -swift-version 6 -O -parse-as-library Sources/HomeAssistantCore/*.swift Tests/Performance/NetworkTransportIntegrationProbe.swift -o /tmp/ha-network-transport-probe
```

Run `python3 Tests/Performance/websocket_server.py 18769` and, in another terminal, `/tmp/ha-network-transport-probe 18769 1000 handshake`. Use a server on port 18772 with `--stall` and run the probe with `18772 100 cancel` or `18772 100 timeout` to exercise Swift task cancellation and a timed-out read. Use a server on port 18773 with `--ping` and run it with `18773 100 ping` to test ping/pong while a read is outstanding. The `race` mode exercises cancellation immediately after starting the task. With a server started using `--auth-invalid`, the `auth-invalid` mode checks that the rejection frame is received. The probe waits after success so `footprint <PID>` can measure memory.

The app uses this transport for direct routes and retains URLSession for proxy routes and failed initial negotiations. A pending read is needed for its pong callback. The authentication test above only checks the received frame; it does not test the app's handling of that frame.

`run_integration.py` also checks a Home Assistant installation hosted beneath `/ha-prefix`, using both the app stream and the direct transport. The local server rejects any request that loses the configured prefix.

The `--oversize` server mode and `oversize` probe mode check that a message larger than 1 MiB is rejected, matching URLSession's default maximum message size. For registry compatibility, start the server with `--registry` and run:

```sh
swiftc -swift-version 6 -O -parse-as-library Sources/HomeAssistantCore/*.swift Tests/Performance/RegistryProbe.swift -o /tmp/ha-registry-probe
/tmp/ha-registry-probe 18780
```

Start that server on port 18780. It returns the three registry responses out of order; the probe verifies decoding and area resolution.

The proxy policy can be checked without changing system settings:

```sh
swiftc -swift-version 6 -O -parse-as-library Sources/HomeAssistantCore/ProxyRoutingPolicy.swift Tests/Performance/ProxyRoutingProbe.swift -o /tmp/ha-proxy-routing-probe
/tmp/ha-proxy-routing-probe
```

It accepts direct routes and explicit bypasses, and rejects HTTP, HTTPS, SOCKS and automatic proxies, malformed discovery settings, and unavailable settings. Automatic discovery requires special handling: CFNetwork may initially return a direct route while discovery is enabled. This synthetic check does not validate a real proxy or every possible system configuration.

For a transport-only comparison with Network.framework, use the server without `--burst` and run:

```sh
swiftc -O -parse-as-library Tests/Performance/NetworkWebSocketProbe.swift -o /tmp/ha-network-websocket-probe
/tmp/ha-network-websocket-probe 18766 1000
```

This comparison verifies the mock authentication and subscription exchanges, but it is not a replacement for compatibility tests of the app's TLS, proxy, redirects, heartbeat, cancellation and reconnection behavior.

To compare redirect handling, start two servers, one forwarding to the other:

```sh
python3 Tests/Performance/websocket_server.py 18769
python3 Tests/Performance/websocket_server.py 18766 --redirect 18769
```

Then run each probe against port `18766`. The URLSession-based app probe follows the redirect. The Network.framework transport-only probe reports a failed handshake on the tested macOS version; a future transport must preserve redirect behavior rather than assume it is automatic.

The prototype can also try Network.framework first and use URLSession when its mock handshake fails:

```sh
/tmp/ha-network-websocket-probe 18769 1000 --fallback
/tmp/ha-network-websocket-probe 18766 20 --fallback
```

The output reports how many connections used the fallback. This only establishes that a fallback is feasible for the local mock; it is not production transport code and does not establish TLS, proxy, authentication failure, timeout, cancellation or live Home Assistant compatibility.

For a negative TLS check, generate a disposable self-signed certificate and start the mock server with it:

```sh
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/ha-test-key.pem -out /tmp/ha-test-cert.pem -days 1 -subj '/CN=localhost'
python3 Tests/Performance/websocket_server.py 18770 --tls /tmp/ha-test-cert.pem /tmp/ha-test-key.pem
/tmp/ha-network-websocket-probe 18770 1 --tls --fallback
```

The last command should fail: neither transport should accept the untrusted certificate. This does not test a valid trusted certificate or establish full TLS compatibility.

To test TLS with a private test authority without changing macOS trust settings, create a CA and a server certificate whose SAN matches the loopback address:

```sh
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/ha-ca-key.pem -out /tmp/ha-ca.pem -days 1 -subj '/CN=HA Tray Test CA' -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign'
openssl req -newkey rsa:2048 -nodes -keyout /tmp/ha-server-key.pem -out /tmp/ha-server.csr -subj '/CN=127.0.0.1'
printf 'subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\nkeyUsage=digitalSignature,keyEncipherment\nbasicConstraints=critical,CA:FALSE\n' > /tmp/ha-server.cnf
openssl x509 -req -in /tmp/ha-server.csr -CA /tmp/ha-ca.pem -CAkey /tmp/ha-ca-key.pem -CAcreateserial -out /tmp/ha-server.pem -days 1 -extfile /tmp/ha-server.cnf
openssl x509 -in /tmp/ha-ca.pem -outform DER -out /tmp/ha-ca.der
python3 Tests/Performance/websocket_server.py 18770 --tls /tmp/ha-server.pem /tmp/ha-server-key.pem
```

In another terminal, `/tmp/ha-network-websocket-probe 18770 20 --tls --test-ca /tmp/ha-ca.der` must succeed, while the same command without `--test-ca` must fail. The test-only anchor still validates the certificate chain and `127.0.0.1` hostname; no system certificate is installed. It does not test URLSession's fallback, public PKI or production server configurations.
