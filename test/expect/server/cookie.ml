(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

let () = ignore Initialize.require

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
  run_cookie_handler ?prefix ?tls target routes |> fun response ->
  Dream.header response "Set-Cookie"

let cookie_path header =
  header
  |> String.split_on_char ';'
  |> List.map String.trim
  |> List.find_opt (String.starts_with ~prefix:"Path=")
  |> Option.value ~default:"Path=<none>"

let%expect_test _ =
  set_cookie_header "/sub/foo"
    [Dream.get "/sub/**" (set_cookie_handler "c" "v")]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/ |}]

let%expect_test _ =
  set_cookie_header ~prefix:"/app" "/app/sub/foo"
    [Dream.get "/sub/**" (set_cookie_handler "c" "v")]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/app |}]

let%expect_test _ =
  set_cookie_header ~prefix:"/app" "/app/sub/foo"
    [Dream.scope "/sub" [] [Dream.get "/foo" (set_cookie_handler "c" "v")]]
  |> Option.get
  |> cookie_path
  |> print_endline;
  [%expect {| Path=/app |}]

let%expect_test _ =
  let set_path =
    set_cookie_header ~prefix:"/app" "/app/sub/foo"
      [Dream.get "/sub/**" (set_cookie_handler "c" "v")]
    |> Option.get
    |> cookie_path
  in
  let drop_path =
    set_cookie_header ~prefix:"/app" "/app/sub/foo"
      [Dream.get "/sub/**" (drop_cookie_handler "c")]
    |> Option.get
    |> cookie_path
  in
  Printf.printf "set: %s\ndrop: %s\n" set_path drop_path;
  [%expect {|
    set: Path=/app
    drop: Path=/app |}]

let%expect_test _ =
  set_cookie_header ~tls:true "/sub/foo"
    [Dream.get "/sub/**" (set_cookie_handler "c" "v")]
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
      Dream.set_cookie ~encrypt:false ~prefix:(Some `Host) response request ""
        "v");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, and no Domain"
    |}]

(* Dream.set_cookie applies the same field validation as Dream.to_set_cookie. *)

let%expect_test _ =
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~domain:"" response request "c" "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~path:(Some "/a;b") response request "c"
        "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~max_age:0. response request "c" "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~max_age:nan response request "c" "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~same_site:(Some `None) response request
        "c" "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~same_site:(Some `None) ~secure:true
        response request "c" "v");
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/a;b\""
    c=v; Max-Age=0; Path=/; HttpOnly; SameSite=Lax
    Invalid_argument "Dream.to_set_cookie: invalid Max-Age nan"
    Invalid_argument "Dream.to_set_cookie: SameSite=None requires the Secure attribute"
    __Host-c=v; Path=/; Secure; HttpOnly; SameSite=None
    |}]

(* The Http and Host-Http prefixes require Secure and HttpOnly. *)

let%expect_test _ =
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~secure:true ~prefix:(Some `Http) response
        request "c" "v");
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie ~encrypt:false ~secure:true ~prefix:(Some `Host_http)
        response request "c" "v");
  [%expect
    {|
    __Http-c=v; Path=/; Secure; HttpOnly; SameSite=Lax
    __Host-Http-c=v; Path=/; Secure; HttpOnly; SameSite=Lax
    |}]

(* Dream.cookie resolves the same new prefix variants as Dream.set_cookie. *)

let%expect_test "Http cookie prefixes are read symmetrically" =
  let get (prefix : [< `Host | `Secure | `Host_http | `Http] option) header =
    let request = Dream.request ~headers:[("Cookie", header)] "" in
    Dream.cookie ~decrypt:false ~secure:true ~prefix request "c"
    |> Option.value ~default:"<none>"
  in
  print_endline (get (Some `Http) "__Http-c=v");
  print_endline (get (Some `Host_http) "__Host-Http-c=v");
  [%expect {|
    v
    v
    |}]

(* Dream.set_cookie applies the 4096-byte limit after encryption: 4000 bytes
   of plaintext is below the limit, but the encrypted value is above it. *)

let%expect_test _ =
  set_cookie_or_exn (fun response request ->
      Dream.set_cookie response request "c" (String.make 4000 'a'));
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: cookie name and value exceed 4096 bytes"
    |}]

(* Dream.drop_cookie accepts the new prefix variants. *)

let%expect_test _ =
  set_cookie_or_exn (fun response request ->
      Dream.drop_cookie ~secure:true ~prefix:(Some `Http) response request "c");
  set_cookie_or_exn (fun response request ->
      Dream.drop_cookie ~secure:true ~prefix:(Some `Host_http) response request
        "c");
  [%expect
    {|
    __Http-c=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; Secure; HttpOnly; SameSite=Lax
    __Host-Http-c=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; Secure; HttpOnly; SameSite=Lax
    |}]
