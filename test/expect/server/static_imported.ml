(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

(* Static-file and conditional-request cases adapted from the test suites of
   other web frameworks. Expectations record Dream's current behavior;
   "Upstream:" comments note where the sources expect something different.
   Each test starts with an "Origin:" comment naming the upstream test and line
   it comes from, or saying that it was added for Dream.

   Sources (cases adapted, not code copied):

   - jshttp/fresh, test/fresh.js (MIT)
     https://github.com/jshttp/fresh/blob/ee7367318cf86a77e8259c63ee014ff0f8853437/test/fresh.js
   - expressjs/serve-static, test/test.js (MIT)
     https://github.com/expressjs/serve-static/blob/6e3606f2892df213e8fa738b51a36ba711e86ce8/test/test.js
   - Elixir Plug, test/plug/static_test.exs (Apache-2.0)
     https://github.com/elixir-plug/plug/blob/f6cb9a9d8d001ed3a5e011312e7bd4726d7f124e/test/plug/static_test.exs
   - actix-files, src/lib.rs (MIT OR Apache-2.0)
     https://github.com/actix/actix-web/tree/98f5b221eafd2095b6d3f3c45bab7d962f00838f/actix-files/src *)

module Message = Dream_pure.Message
module Stream = Dream_pure.Stream

let () = ignore Initialize.require

let status response = Dream.status_to_int (Dream.status response)

(* Conditional requests. The loader answers with fixed validators. *)

let last_modified = "Sat, 01 Jan 2000 00:00:00 GMT"

let validator_loader headers _local_root _path _request =
  Message.response
    ~headers:(("Content-Type", "text/plain") :: headers)
    (Stream.string "body") Stream.null
  |> Lwt.return

let conditional
    ?(etag = Some "\"foo\"") ?(last_modified = Some last_modified) headers =
  let validators =
    (match etag with
      | None -> []
      | Some e -> [("ETag", e)])
    @
    match last_modified with
    | None -> []
    | Some l -> [("Last-Modified", l)]
  in
  let app =
    Dream.router
      [
        Dream.any "/static/**"
          (Dream.static ~loader:(validator_loader validators) "www");
      ]
  in
  let response =
    Dream.test app (Dream.request ~headers ~target:"/static/x" "")
  in
  let shown =
    headers
    |> List.map (fun (name, value) -> Printf.sprintf "%s: %S" name value)
    |> String.concat ", "
  in
  Printf.printf "%i  %s\n" (status response) shown

(* Origin: jshttp/fresh test/fresh.js, "when requested with If-None-Match"
   (L6-L93). The response's ETag is "foo" unless stated otherwise. *)
let%expect_test _ =
  conditional [];
  conditional [("If-None-Match", "\"foo\"")];
  conditional ~etag:(Some "\"bar\"") [("If-None-Match", "\"foo\"")];
  conditional [("If-None-Match", "\"bar\" , \"foo\"")];
  conditional [("If-None-Match", "\"bar\",\t\"foo\"")];
  conditional ~etag:None ~last_modified:None [("If-None-Match", "\"foo\"")];
  conditional ~etag:(Some "W/\"foo\"") [("If-None-Match", "W/\"foo\"")];
  conditional ~etag:(Some "\"foo\"") [("If-None-Match", "W/\"foo\"")];
  conditional [("If-None-Match", "\"foo\"")];
  conditional ~etag:(Some "W/\"foo\"") [("If-None-Match", "\"foo\"")];
  conditional [("If-None-Match", "*")];
  conditional [("If-None-Match", "*, \"bar\"")];
  conditional [("If-None-Match", "\"bar\", *")];
  [%expect
    {|
    200
    304  If-None-Match: "\"foo\""
    200  If-None-Match: "\"foo\""
    304  If-None-Match: "\"bar\" , \"foo\""
    304  If-None-Match: "\"bar\",\t\"foo\""
    200  If-None-Match: "\"foo\""
    304  If-None-Match: "W/\"foo\""
    304  If-None-Match: "W/\"foo\""
    304  If-None-Match: "\"foo\""
    304  If-None-Match: "\"foo\""
    304  If-None-Match: "*"
    200  If-None-Match: "*, \"bar\""
    200  If-None-Match: "\"bar\", *" |}]
(* Upstream (fresh): stale (200) without a precondition, on a mismatch, and
     without an ETag; "*" is ignored unless it is the only value, so
     "*, \"bar\"" is stale. Go, by contrast, matches "*" anywhere: fs.go's
     checkIfNoneMatch (L535-L563) answers 304 when a "*" appears anywhere in
     the list, so "\"bar\", *" is a match there. No action: Dream agrees with
     fresh, and with RFC 9110 §13.1.2. Such a value is neither "*" nor a list
     of entity-tags, so the precondition is ignored and the full response is
     sent. *)

(* Origin: jshttp/fresh test/fresh.js, "when requested with Cache-Control:
   no-cache" (L172-L193). *)
let%expect_test _ =
  conditional [("Cache-Control", "no-cache")];
  conditional [("Cache-Control", "no-cache"); ("If-None-Match", "\"foo\"")];
  conditional ~etag:None ~last_modified:(Some last_modified)
    [
      ("Cache-Control", "no-cache");
      ("If-Modified-Since", "Sat, 01 Jan 2000 01:00:00 GMT");
    ];
  [%expect
    {|
    200  Cache-Control: "no-cache"
    304  Cache-Control: "no-cache", If-None-Match: "\"foo\""
    304  Cache-Control: "no-cache", If-Modified-Since: "Sat, 01 Jan 2000 01:00:00 GMT" |}]
(* Upstream (fresh): all stale (200). Go, Starlette and actix ignore the
     directive. No action: Dream sides with the majority; no-cache in a
     request addresses caches (RFC 9111 §5.2.1.4), not the origin server. *)

(* Origin: not from an upstream suite; added for Dream. Range is not
   supported: the full representation is always sent (see Dream.static). *)
let%expect_test _ =
  conditional [("Range", "bytes=0-1")];
  conditional [("Range", "bytes=9-50")];
  conditional [("If-Range", "\"foo\""); ("Range", "bytes=0-1")];
  [%expect
    {|
    200  Range: "bytes=0-1"
    200  Range: "bytes=9-50"
    200  If-Range: "\"foo\"", Range: "bytes=0-1" |}]

(* Methods. The loader answers with validators, so that a precondition could
   apply. The route is Dream.any, so that every method reaches Dream.static:
   with Dream.get, as in the example in dream.mli, the router answers the other
   methods itself (see the last test of this section). *)

let static_handler =
  Dream.static
    ~loader:
      (validator_loader [("ETag", "\"foo\""); ("Last-Modified", last_modified)])
    "www"

let method_app = Dream.router [Dream.any "/static/**" static_handler]

let send ?(app = method_app) ?(headers = []) method_ =
  let response =
    Dream.test app (Dream.request ~method_ ~headers ~target:"/static/x" "")
  in
  let allow = Option.value (Dream.header response "Allow") ~default:"-" in
  let request_headers =
    match headers with
    | [] -> ""
    | _ ->
      "  Req-Headers: "
      ^ String.concat ", "
          (List.map
             (fun (name, value) -> Printf.sprintf "%s: %S" name value)
             headers)
  in
  Printf.printf "%-7s %i  Allow: %s%s\n"
    (Dream.method_to_string method_)
    (status response) allow request_headers

(* Origin: expressjs/serve-static test/test.js, L91 (HEAD), L99 (POST) and
   L338 (OPTIONS); actix-files src/lib.rs, L1011 (POST) and L1019 (PUT); Plug
   test/plug/static_test.exs, L244 (POST). DELETE added for Dream. *)
let%expect_test _ =
  send `HEAD;
  send `POST;
  send `OPTIONS;
  send `PUT;
  send `DELETE;
  [%expect
    {|
    HEAD    200  Allow: -
    POST    405  Allow: GET, HEAD
    OPTIONS 405  Allow: GET, HEAD
    PUT     405  Allow: GET, HEAD
    DELETE  405  Allow: GET, HEAD |}]
(* Upstream: actix and serve-static (without fallthrough) also answer 405,
   serve-static with "Allow: GET, HEAD"; Plug passes the request on. *)

(* Origin: actix-files src/lib.rs, test_if_none_match_post (L141) and
   test_if_modified_since_post (L188). *)
let%expect_test _ =
  send ~headers:[("If-None-Match", "\"foo\"")] `POST;
  send ~headers:[("If-None-Match", "*")] `POST;
  send ~headers:[("If-Modified-Since", last_modified)] `POST;
  [%expect
    {|
    POST    405  Allow: GET, HEAD  Req-Headers: If-None-Match: "\"foo\""
    POST    405  Allow: GET, HEAD  Req-Headers: If-None-Match: "*"
    POST    405  Allow: GET, HEAD  Req-Headers: If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT" |}]
(* Upstream (actix): the origin tests call NamedFile directly, which does not
   check the method; a matching If-None-Match gives 412 there and
   If-Modified-Since is ignored (200). No action: without the precondition the
   answer is 405, so the precondition is ignored (RFC 9110 §13.2.1). *)

(* Origin: not from an upstream suite; added for Dream. The route of the
   example in dream.mli: the router passes HEAD to the Dream.get route, and
   answers 405 to the other methods, before Dream.static sees them. *)
let%expect_test _ =
  let app = Dream.router [Dream.get "/static/**" static_handler] in
  send ~app `HEAD;
  send ~app `POST;
  [%expect {|
    HEAD    200  Allow: -
    POST    405  Allow: GET, HEAD |}]
