(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

module Message = Dream_pure.Message
module Stream = Dream_pure.Stream

let () = ignore Initialize.require

let etag = "\"abc\""
let lm0 = "Sat, 01 Jan 2000 00:00:00 GMT"
let lm1 = "Sat, 01 Jan 2000 01:00:00 GMT"

(* A body stream that records whether it has been closed. Its reading function
   never completes: nothing in these tests reads it. *)
let tracked_body () =
  let closed = ref false in
  let reader =
    Stream.reader
      ~read:(fun ~data:_ ~flush:_ ~ping:_ ~pong:_ ~close:_ ~exn:_ -> ())
      ~close:(fun _code -> closed := true)
      ~abort:(fun _exn -> ())
  in
  (Stream.stream reader Stream.no_writer, closed)

(* A custom loader whose response carries validators, a Content-Location, and
   headers a 304 must not keep. *)
let loader ?last_modified body _local_root _path _request =
  let headers =
    (match last_modified with
      | None -> []
      | Some value -> [("Last-Modified", value)])
    @ [
        ("Content-Type", "text/plain");
        ("Content-Location", "/static/hello.en");
        ("ETag", etag);
        ("X-Custom", "dropped on 304");
      ]
  in
  Message.response ~headers body Stream.null |> Lwt.return

let run ?(headers = []) ?last_modified () =
  let body, closed = tracked_body () in
  let app =
    Dream.router
      [
        Dream.get "/static/**"
          (Dream.static ~loader:(loader ?last_modified body) "www");
      ]
  in
  let response =
    Dream.test app (Dream.request ~headers ~target:"/static/hello" "")
  in
  Printf.printf "%i\n" (Dream.status_to_int (Dream.status response));
  Dream.all_headers response
  |> List.sort compare
  |> List.iter (fun (name, value) -> Printf.printf "%s: %s\n" name value);
  Printf.printf "body closed: %b\n" !closed

(* A matching If-None-Match yields a 304 that keeps Content-Location alongside
   the validators (RFC 9110 §15.4.5), and closes the loader's body. *)
let%expect_test _ =
  run ~headers:[("If-None-Match", etag)] ();
  [%expect
    {|
    304
    Content-Location: /static/hello.en
    ETag: "abc"
    body closed: true |}]

(* Without a matching precondition, the loader's response passes through
   untouched and its body is left open for the server to send. *)
let%expect_test _ =
  run ~headers:[("If-None-Match", "\"stale\"")] ();
  [%expect
    {|
    200
    Content-Location: /static/hello.en
    Content-Type: text/plain
    ETag: "abc"
    X-Custom: dropped on 304
    body closed: false |}]

(* If-Modified-Since is consulted only when If-None-Match is absent. A matching
   ETag wins even when the date is stale, and a non-matching ETag prevents the
   date from producing 304. *)
let%expect_test _ =
  run ~last_modified:lm1
    ~headers:[("If-None-Match", etag); ("If-Modified-Since", lm0)]
    ();
  run ~last_modified:lm0
    ~headers:[("If-None-Match", "\"stale\""); ("If-Modified-Since", lm1)]
    ();
  [%expect
    {|
    304
    Content-Location: /static/hello.en
    ETag: "abc"
    Last-Modified: Sat, 01 Jan 2000 01:00:00 GMT
    body closed: true
    200
    Content-Location: /static/hello.en
    Content-Type: text/plain
    ETag: "abc"
    Last-Modified: Sat, 01 Jan 2000 00:00:00 GMT
    X-Custom: dropped on 304
    body closed: false |}]

(* Without Last-Modified, If-Modified-Since is ignored. *)
let%expect_test _ =
  run ~headers:[("If-Modified-Since", lm0)] ();
  [%expect
    {|
    200
    Content-Location: /static/hello.en
    Content-Type: text/plain
    ETag: "abc"
    X-Custom: dropped on 304
    body closed: false |}]

(* A fresh If-Modified-Since produces a 304 with only allowed headers and closes
   the loader's body. *)
let%expect_test _ =
  run ~last_modified:lm0 ~headers:[("If-Modified-Since", lm1)] ();
  [%expect
    {|
    304
    Content-Location: /static/hello.en
    ETag: "abc"
    Last-Modified: Sat, 01 Jan 2000 00:00:00 GMT
    body closed: true |}]

(* Conditional requests against a loader that answers with fixed validators. *)

let validator_loader ?(status = `OK) headers _local_root _path _request =
  Message.response ~status
    ~headers:(("Content-Type", "text/plain") :: headers)
    (Stream.string "body") Stream.null
  |> Lwt.return

let conditional ?(status = `OK) ?etag ~last_modified headers =
  let validators =
    (match etag with
      | None -> []
      | Some e -> [("ETag", e)])
    @ [("Last-Modified", last_modified)]
  in
  let app =
    Dream.router
      [
        Dream.get "/static/**"
          (Dream.static ~loader:(validator_loader ~status validators) "www");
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
  Printf.printf "%i  %s\n" (Dream.status_to_int (Dream.status response)) shown

(* Origin: jshttp/fresh test/fresh.js, "when requested with If-Modified-Since"
   (L96-L135), at
   https://github.com/jshttp/fresh/blob/ee7367318cf86a77e8259c63ee014ff0f8853437/test/fresh.js#L96-L135 *)
let%expect_test _ =
  conditional ~last_modified:lm1 [("If-Modified-Since", lm0)];
  conditional ~last_modified:lm0 [("If-Modified-Since", lm1)];
  conditional ~last_modified:lm0 [("If-Modified-Since", "foo")];
  conditional ~last_modified:"foo" [("If-Modified-Since", lm0)];
  [%expect
    {|
    200  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    304  If-Modified-Since: "Sat, 01 Jan 2000 01:00:00 GMT"
    200  If-Modified-Since: "foo"
    200  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT" |}]

(* Origin: not from an upstream suite; added for Dream. An exact match, two
   identical invalid strings that must not count as dates, the same date in
   RFC 850 and asctime formats, and a lowercase date. *)
let%expect_test _ =
  conditional ~last_modified:lm0 [("If-Modified-Since", lm0)];
  conditional ~last_modified:"foo" [("If-Modified-Since", "foo")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Saturday, 01-Jan-00 00:00:00 GMT")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Sat Jan  1 00:00:00 2000")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "sat, 01 jan 2000 00:00:00 GMT")];
  [%expect
    {|
    304  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    200  If-Modified-Since: "foo"
    304  If-Modified-Since: "Saturday, 01-Jan-00 00:00:00 GMT"
    304  If-Modified-Since: "Sat Jan  1 00:00:00 2000"
    200  If-Modified-Since: "sat, 01 jan 2000 00:00:00 GMT" |}]

(* Origin: not from an upstream suite; added for Dream. Dates that do not
   parse, so that If-Modified-Since is ignored: an impossible day, trailing
   characters, and a missing "GMT". Then the RFC 850 century rule: "99" is
   1999, earlier than Last-Modified, so the resource was modified, and "00" is
   2000. *)
let%expect_test _ =
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Wed, 30 Feb 2000 00:00:00 GMT")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Sat, 01 Jan 2000 00:00:00 GMT x")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Sat, 01 Jan 2000 00:00:00")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Friday, 31-Dec-99 23:59:59 GMT")];
  conditional ~last_modified:lm0
    [("If-Modified-Since", "Saturday, 01-Jan-00 00:00:01 GMT")];
  [%expect
    {|
    200  If-Modified-Since: "Wed, 30 Feb 2000 00:00:00 GMT"
    200  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT x"
    200  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00"
    200  If-Modified-Since: "Friday, 31-Dec-99 23:59:59 GMT"
    304  If-Modified-Since: "Saturday, 01-Jan-00 00:00:01 GMT" |}]

(* Origin: not from an upstream suite; added for Dream. An If-None-Match with
   no entity-tags (empty or only a comma), and an If-None-Match with no ETag in
   the response, each with a matching If-Modified-Since. If-None-Match takes
   precedence. *)
let%expect_test _ =
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-None-Match", ""); ("If-Modified-Since", lm0)];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-None-Match", ","); ("If-Modified-Since", lm0)];
  conditional ~last_modified:lm0
    [("If-None-Match", "\"foo\""); ("If-Modified-Since", lm0)];
  [%expect
    {|
    200  If-None-Match: "", If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    200  If-None-Match: ",", If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    200  If-None-Match: "\"foo\"", If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT" |}]

(* Origin: not from an upstream suite; added for Dream. A quoted ETag
   containing a comma, which RFC 9110 §8.8.3 allows and only a custom loader
   can produce, alone and in a list. Then entity-tags that are not quoted
   strings: Go's scanETag (in fs.go, at
   https://github.com/golang/go/blob/5e9534e62225b2f58f3b4b3d410e63f29f6566f5/src/net/http/fs.go,
   not in its tests) does not parse them, so they never match. *)
let%expect_test _ =
  conditional ~etag:"\"a,b\"" ~last_modified:lm0 [("If-None-Match", "\"a,b\"")];
  conditional ~etag:"\"a,b\"" ~last_modified:lm0
    [("If-None-Match", "\"x\", \"a,b\"")];
  conditional ~etag:"\"a,b\"" ~last_modified:lm0 [("If-None-Match", "\"a")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-None-Match", "w/\"foo\"")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0 [("If-None-Match", "foo")];
  conditional ~etag:"foo" ~last_modified:lm0 [("If-None-Match", "foo")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0 [("If-None-Match", "W/")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0 [("If-None-Match", "W/\"truc")];
  [%expect
    {|
    304  If-None-Match: "\"a,b\""
    304  If-None-Match: "\"x\", \"a,b\""
    200  If-None-Match: "\"a"
    200  If-None-Match: "w/\"foo\""
    200  If-None-Match: "foo"
    200  If-None-Match: "foo"
    200  If-None-Match: "W/"
    200  If-None-Match: "W/\"truc" |}]
(* Go gives the same results. *)

(* A comma is mandatory between entity-tags: whitespace alone does not
   separate them, so the list is malformed and matches nothing (RFC 9110
   §5.6.1). OWS is allowed around the comma, [W/] is ignored by weak
   comparison, and the characters inside an opaque tag must be [etagc], so a
   space or tab does not belong there. *)
let%expect_test _ =
  conditional ~etag:"\"a\"" ~last_modified:lm0
    [("If-None-Match", "\"a\" \"b\"")];
  conditional ~etag:"\"b\"" ~last_modified:lm0
    [("If-None-Match", "\"a\" \"b\"")];
  conditional ~etag:"\"a\"" ~last_modified:lm0
    [("If-None-Match", "\"a\"\t\"b\"")];
  conditional ~etag:"\"a,b\"" ~last_modified:lm0
    [("If-None-Match", "\"x\" , \"a,b\"")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-None-Match", "W/\"foo\"")];
  conditional ~etag:"W/\"foo\"" ~last_modified:lm0
    [("If-None-Match", "\"foo\"")];
  conditional ~etag:"\"a b\"" ~last_modified:lm0 [("If-None-Match", "\"a b\"")];
  conditional ~etag:"\"a\tb\"" ~last_modified:lm0
    [("If-None-Match", "\"a\tb\"")];
  [%expect
    {|
    200  If-None-Match: "\"a\" \"b\""
    200  If-None-Match: "\"a\" \"b\""
    200  If-None-Match: "\"a\"\t\"b\""
    304  If-None-Match: "\"x\" , \"a,b\""
    304  If-None-Match: "W/\"foo\""
    304  If-None-Match: "\"foo\""
    200  If-None-Match: "\"a b\""
    200  If-None-Match: "\"a\tb\"" |}]

(* If-Match and If-Unmodified-Since. *)

(* A failing If-Match yields a 412 with no body, and closes the loader's
   body. *)
let%expect_test _ =
  run ~headers:[("If-Match", "\"stale\"")] ();
  [%expect {|
    412
    body closed: true |}]

(* Origin: Go src/net/http/fs_test.go, testServeContent (L943):
   ifmatch_matches, ifmatch_star, ifmatch_failed, ifmatch_fails_on_weak_etag,
   if_unmodified_since_true and if_unmodified_since_false (L1138-L1190), at
   https://github.com/golang/go/blob/5e9534e62225b2f58f3b4b3d410e63f29f6566f5/src/net/http/fs_test.go#L1138-L1190 *)
let%expect_test _ =
  conditional ~etag:"\"A\"" ~last_modified:lm0 [("If-Match", "\"Z\", \"A\"")];
  conditional ~etag:"\"A\"" ~last_modified:lm0 [("If-Match", "*")];
  conditional ~etag:"\"A\"" ~last_modified:lm0 [("If-Match", "\"B\"")];
  conditional ~etag:"W/\"A\"" ~last_modified:lm0 [("If-Match", "W/\"A\"")];
  conditional ~last_modified:lm0 [("If-Unmodified-Since", lm0)];
  conditional ~last_modified:lm0
    [("If-Unmodified-Since", "Fri, 31 Dec 1999 23:59:58 GMT")];
  [%expect
    {|
    200  If-Match: "\"Z\", \"A\""
    200  If-Match: "*"
    412  If-Match: "\"B\""
    412  If-Match: "W/\"A\""
    200  If-Unmodified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    412  If-Unmodified-Since: "Fri, 31 Dec 1999 23:59:58 GMT" |}]

(* Origin: pillarjs/send test/send.js, "where If-Match is set" (L471-L503) and
   "where If-Unmodified-Since is set" (L560-L592), at
   https://github.com/pillarjs/send/blob/4d246b3429f3ea44bb3a3193ef30d4497400f8ef/test/send.js#L471-L592
   An unparseable If-Unmodified-Since is ignored. *)
let%expect_test _ =
  conditional ~etag:"\"foo\"" ~last_modified:lm0 [("If-Match", "*")];
  conditional ~etag:"\"baz\"" ~last_modified:lm0
    [("If-Match", "\"foo\",, \"bar\" ,")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-Match", "\"foo\", \"bar\", \"foo\"")];
  conditional ~last_modified:lm0 [("If-Unmodified-Since", lm0)];
  conditional ~last_modified:lm0
    [("If-Unmodified-Since", "Fri, 31 Dec 1999 23:59:00 GMT")];
  conditional ~last_modified:lm0 [("If-Unmodified-Since", "foo")];
  [%expect
    {|
    200  If-Match: "*"
    412  If-Match: "\"foo\",, \"bar\" ,"
    200  If-Match: "\"foo\", \"bar\", \"foo\""
    200  If-Unmodified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    412  If-Unmodified-Since: "Fri, 31 Dec 1999 23:59:00 GMT"
    200  If-Unmodified-Since: "foo" |}]

(* Origin: actix-files src/lib.rs, test_if_match_overrides_if_unmodified_since
   (L250) and test_if_match_failure_with_if_unmodified_since (L264), at
   https://github.com/actix/actix-web/blob/98f5b221eafd2095b6d3f3c45bab7d962f00838f/actix-files/src/lib.rs#L250-L276
   If-Match takes precedence over If-Unmodified-Since. *)
let%expect_test _ =
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [
      ("If-Match", "\"foo\"");
      ("If-Unmodified-Since", "Thu, 01 Jan 1970 00:00:00 GMT");
    ];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-Match", "\"nonmatching-etag\""); ("If-Unmodified-Since", lm0)];
  [%expect
    {|
    200  If-Match: "\"foo\"", If-Unmodified-Since: "Thu, 01 Jan 1970 00:00:00 GMT"
    412  If-Match: "\"nonmatching-etag\"", If-Unmodified-Since: "Sat, 01 Jan 2000 00:00:00 GMT" |}]

(* Origin: not from an upstream suite; added for Dream. An If-Match with no
   entity-tags, with a matching If-Unmodified-Since, then an If-Match that is
   not a list of entity-tags, and an If-Match listing a tag when the response
   has no ETag. *)
let%expect_test _ =
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-Match", ""); ("If-Unmodified-Since", lm0)];
  conditional ~etag:"\"foo\"" ~last_modified:lm0 [("If-Match", "foo")];
  conditional ~last_modified:lm0 [("If-Match", "\"foo\"")];
  [%expect
    {|
    412  If-Match: "", If-Unmodified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    412  If-Match: "foo"
    412  If-Match: "\"foo\"" |}]

(* Repeated precondition
   fields are joined as comma-separated lists (RFC 9110 §5.3): repeated
   If-Match and If-None-Match fields combine into one list. Repeated date fields
   become a list and are ignored (RFC 9110 §13.1.3, §13.1.4). *)
let%expect_test _ =
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-Match", "\"bar\""); ("If-Match", "\"foo\"")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-None-Match", "\"bar\""); ("If-None-Match", "\"foo\"")];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [
      ("If-Unmodified-Since", "Fri, 31 Dec 1999 23:59:59 GMT");
      ("If-Unmodified-Since", lm0);
    ];
  conditional ~etag:"\"foo\"" ~last_modified:lm0
    [("If-Modified-Since", lm0); ("If-Modified-Since", lm0)];
  [%expect
    {|
    200  If-Match: "\"bar\"", If-Match: "\"foo\""
    304  If-None-Match: "\"bar\"", If-None-Match: "\"foo\""
    200  If-Unmodified-Since: "Fri, 31 Dec 1999 23:59:59 GMT", If-Unmodified-Since: "Sat, 01 Jan 2000 00:00:00 GMT"
    200  If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT", If-Modified-Since: "Sat, 01 Jan 2000 00:00:00 GMT" |}]

(* If-Match requires a
   strong ETag on both sides, so a weak response ETag cannot match even an
   identical strong tag, and a weak request tag cannot match a strong response
   ETag. [*] still succeeds without any ETag. *)
let%expect_test _ =
  conditional ~etag:"W/\"A\"" ~last_modified:lm0 [("If-Match", "\"A\"")];
  conditional ~etag:"\"A\"" ~last_modified:lm0 [("If-Match", "W/\"A\"")];
  conditional ~last_modified:lm0 [("If-Match", "*")];
  [%expect
    {|
    412  If-Match: "\"A\""
    412  If-Match: "W/\"A\""
    200  If-Match: "*" |}]

(* Preconditions apply to
   any successful loader response, not just 200 OK (RFC 9110 §13.2.1). *)
let%expect_test _ =
  conditional ~status:`Partial_Content ~etag:"\"A\"" ~last_modified:lm0
    [("If-Match", "\"B\"")];
  conditional ~status:`Partial_Content ~etag:"\"A\"" ~last_modified:lm0
    [("If-Match", "\"A\"")];
  conditional ~status:`Partial_Content ~etag:"\"A\"" ~last_modified:lm0
    [("If-None-Match", "\"A\"")];
  conditional ~status:`Partial_Content ~etag:"\"A\"" ~last_modified:lm0
    [("If-Unmodified-Since", "Fri, 31 Dec 1999 23:59:59 GMT")];
  [%expect
    {|
    412  If-Match: "\"B\""
    206  If-Match: "\"A\""
    304  If-None-Match: "\"A\""
    412  If-Unmodified-Since: "Fri, 31 Dec 1999 23:59:59 GMT" |}]

(* Dream.from_filesystem, in a temporary directory. *)

let with_temp_root f =
  let root =
    Filename.concat
      (Filename.get_temp_dir_name ())
      (Printf.sprintf "dream-static-%i-%i" (Unix.getpid ())
         (Random.State.bits (Random.State.make_self_init ())))
  in
  Unix.mkdir root 0o700;
  let rec remove path =
    match (Unix.lstat path).st_kind with
    | Unix.S_DIR ->
      Array.iter
        (fun entry -> remove (Filename.concat path entry))
        (Sys.readdir path);
      Unix.rmdir path
    | _ -> Unix.unlink path
  in
  Fun.protect ~finally:(fun () -> remove root) (fun () -> f root)

let serve root target =
  let app = Dream.router [Dream.get "/static/**" (Dream.static root)] in
  let response = Dream.test app (Dream.request ~target "") in
  match Dream.status_to_int (Dream.status response) with
  | 200 ->
    let body = Lwt_main.run (Dream.body response) in
    Printf.printf "%-18S 200 %S\n" target body
  | n -> Printf.printf "%-18S %i\n" target n

(* Origin: not from an upstream suite; added for Dream. A FIFO, next to a
   regular file and a directory. *)
let%expect_test _ =
  with_temp_root (fun root ->
      let channel = open_out_bin (Filename.concat root "name.txt") in
      output_string channel "name";
      close_out channel;
      Unix.mkdir (Filename.concat root "dir") 0o700;
      Unix.mkfifo (Filename.concat root "fifo") 0o600;
      serve root "/static/name.txt";
      serve root "/static/dir";
      serve root "/static/fifo");
  [%expect
    {|
    "/static/name.txt" 200 "name"
    "/static/dir"      404
    "/static/fifo"     404 |}]

let write root name content =
  let channel = open_out_bin (Filename.concat root name) in
  output_string channel content;
  close_out channel

(* Origin: not from an upstream suite; added for Dream. A NUL byte in a path
   component must be rejected, because the file system would open the truncated
   path while the MIME lookup would use the full path, letting the suffix choose
   the Content-Type. Also check Dream.from_filesystem used directly. *)
let%expect_test _ =
  with_temp_root (fun root ->
      write root "name.txt" "name";
      write root "name.txt.html" "html";
      serve root "/static/name.txt";
      serve root "/static/name.txt.html";
      serve root "/static/name.txt%00.html";
      serve root "/static/name.txt%00.txt";
      let response =
        Dream.test
          (Dream.from_filesystem root "name.txt\000.html")
          (Dream.request ~target:"/" "")
      in
      Printf.printf "direct %i\n" (Dream.status_to_int (Dream.status response)));
  [%expect
    {|
    "/static/name.txt" 200 "name"
    "/static/name.txt.html" 200 "html"
    "/static/name.txt%00.html" 404
    "/static/name.txt%00.txt" 404
    direct 404 |}]
