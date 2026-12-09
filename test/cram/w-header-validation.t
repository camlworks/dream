Dream rejects request headers containing control characters such as bare LF
before they reach the application. The request is answered with 400 and the
connection is closed.

  $ start_server hello
  $ curl_cmd / > /dev/null

  $ exec 3<>/dev/tcp/127.0.0.1/$DREAM_PORT
  $ printf 'GET / HTTP/1.1\r\nHost: localhost\r\nX-Test: a\nInjected: yes\r\nConnection: close\r\n\r\n' >&3
  $ head -n 1 <&3 | tr -d '\r'
  HTTP/1.1 400 Bad Request
  $ exec 3<&-
  $ exec 3>&-
