(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)



let () =
  ignore Initialize.require



let set_cookie_handler name value request =
  let response = Dream.response "" in
  Dream.set_cookie ~encrypt:false response request name value;
  Lwt.return response

let drop_cookie_handler name request =
  let response = Dream.response "" in
  Dream.drop_cookie response request name;
  Lwt.return response

let run_cookie_handler ?(prefix = "") ?(tls = false) target routes =
  let request = Dream.request ~target "" in
  Dream__server.Helpers.set_tls request tls;
  Dream.test ~prefix (Dream.router routes) request

let set_cookie_header ?prefix ?tls target routes =
  run_cookie_handler ?prefix ?tls target routes
  |> fun response -> Dream.header response "Set-Cookie"

let cookie_path header =
  header
  |> String.split_on_char ';'
  |> List.map String.trim
  |> List.find_opt (String.starts_with ~prefix:"Path=")
  |> Option.value ~default:"Path=<none>"



let%expect_test _ =
  set_cookie_header "/sub/foo" [
    Dream.get "/sub/**" (set_cookie_handler "c" "v");
  ]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/ |}]

let%expect_test _ =
  set_cookie_header ~prefix:"/app" "/app/sub/foo" [
    Dream.get "/sub/**" (set_cookie_handler "c" "v");
  ]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/app |}]

let%expect_test _ =
  set_cookie_header ~prefix:"/app" "/app/sub/foo" [
    Dream.scope "/sub" [] [
      Dream.get "/foo" (set_cookie_handler "c" "v");
    ];
  ]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/app |}]

let%expect_test _ =
  let set_path =
    set_cookie_header ~prefix:"/app" "/app/sub/foo" [
      Dream.get "/sub/**" (set_cookie_handler "c" "v");
    ]
    |> Option.get
    |> cookie_path
  in
  let drop_path =
    set_cookie_header ~prefix:"/app" "/app/sub/foo" [
      Dream.get "/sub/**" (drop_cookie_handler "c");
    ]
    |> Option.get
    |> cookie_path
  in
  Printf.printf "set: %s\ndrop: %s\n" set_path drop_path;
  [%expect {|
    set: Path=/app
    drop: Path=/app |}]

let%expect_test _ =
  set_cookie_header ~tls:true "/sub/foo" [
    Dream.get "/sub/**" (set_cookie_handler "c" "v");
  ]
  |> Option.get
  |> print_endline;
  [%expect {|
    __Host-c=v; Path=/; Secure; HttpOnly; SameSite=Lax |}]



(* Servers must not produce nameless cookies (RFC 10025 §4.1.1). Without a
   prefix, Dream.set_cookie and Dream.drop_cookie pass the name through, so an
   empty name gives a nameless cookie. With a prefix, the name is the prefix.
   See #489. *)

let set_cookie_or_exn f =
  let request = Dream.request "" in
  let response = Dream.response "" in
  match f response request with
  | () ->
    Dream.header response "Set-Cookie"
    |> Option.value ~default:"<none>"
    |> print_endline
  | exception Invalid_argument message ->
    Printf.printf "Invalid_argument %S\n" message

(* Origin: not from an upstream suite; added for Dream. *)
let%expect_test _ =
  set_cookie_or_exn (fun response request ->
    Dream.set_cookie ~encrypt:false ~prefix:None response request "" "v");
  set_cookie_or_exn (fun response request ->
    Dream.set_cookie ~encrypt:false response request "" "v");
  set_cookie_or_exn (fun response request ->
    Dream.drop_cookie response request "");
  set_cookie_or_exn (fun response request ->
    Dream.set_cookie ~encrypt:false ~prefix:(Some `Host) response request
      "" "v");
  [%expect {|
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    __Host-=v; Path=/; HttpOnly; SameSite=Lax
    |}]



(* User agents ignore a cookie whose name and value together are longer than
   4096 octets, and an attribute value longer than 1024 octets (RFC 10025 §5.6),
   without telling the server. *)

(* Prints warnings, which the tests otherwise don't report. *)
let with_warnings f =
  Logs.set_reporter {Logs.report = fun src level ~over k format ->
    format (fun ?header:_ ?tags:_ format ->
      Format.kfprintf (fun _ -> over (); k ()) Format.std_formatter
        ("%s %s: " ^^ format ^^ "@.")
        (Logs.level_to_string (Some level)) (Logs.Src.name src))};
  Fun.protect f ~finally:(fun () -> Logs.set_reporter Logs.nop_reporter)

(* Origin: Werkzeug test_http.py, test_cookie_maxsize (L473), adapted to
   Dream.set_cookie, at
   https://github.com/pallets/werkzeug/blob/0f43c6ebd426039e4b99ec22535c2c8a2ec2f69f/tests/test_http.py#L473
   Then an over-long Path. *)
let%expect_test _ =
  with_warnings (fun () ->
    let set ~path name value =
      Dream.set_cookie ~encrypt:false ~path
        (Dream.response "") (Dream.request "") name value
    in
    set "foo" (String.make 4093 'a') ~path:(Some "/");
    set "foo" (String.make 4094 'a') ~path:(Some "/");
    set "foo" "bar" ~path:(Some ("/" ^ String.make 1024 'p')));
  [%expect {|
    warning dream.cookie: Cookie 'foo': name and value are 4097 octets; user agents drop cookies over 4096
    warning dream.cookie: Cookie 'foo': Path is 1025 octets; user agents ignore attributes over 1024 |}]
