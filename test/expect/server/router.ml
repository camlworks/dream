(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

(* TODO Decide what to do this based on the deprecation (or not) of val path. *)
module Dream = struct
  include Dream
  let path = path [@ocaml.warning "-3"]
end

let () = ignore Initialize.require

let path request =
  Dream.path request |> String.concat "/" |> fun path -> "/" ^ path

let wildcard_prefix = Dream__server.Router.wildcard_prefix

let show_tokens route =
  try
    Dream__server.Router.parse route
    |> List.map (function
      | Dream__server.Router.Literal s -> Printf.sprintf "%S" s
      | Dream__server.Router.Param s -> Printf.sprintf ":%S" s
      | Dream__server.Router.Wildcard s -> Printf.sprintf "*%S" s)
    |> String.concat "; "
    |> Printf.printf "[%s]\n"
  with Failure message -> print_endline message

let%expect_test _ =
  show_tokens "";
  show_tokens "abc";
  show_tokens "/";
  show_tokens "/abc";
  show_tokens "/abc/";
  show_tokens "/abc/def/";
  show_tokens "/abc//def/";
  show_tokens "//abc/def/";
  show_tokens "/abc/def//";
  show_tokens "/abc/:def/";
  show_tokens "/abc/:def";
  show_tokens "/:";
  show_tokens "/abc/:";
  show_tokens "/abc/:/";
  show_tokens "/abc/de:f/";
  [%expect
    {|
    []
    ["abc"]
    [""]
    ["abc"]
    ["abc"; ""]
    ["abc"; "def"; ""]
    ["abc"; "def"; ""]
    ["abc"; "def"; ""]
    ["abc"; "def"; ""]
    ["abc"; :"def"; ""]
    ["abc"; :"def"]
    Empty path parameter name in '/:'
    Empty path parameter name in '/abc/:'
    Empty path parameter name in '/abc/:/'
    ["abc"; "de:f"; ""] |}]

let%expect_test _ =
  show_tokens "/**";
  show_tokens "/abc/**";
  show_tokens "/abc/**/";
  show_tokens "/abc/**/ghi";
  show_tokens "/abc/*def/";
  show_tokens "/abc/*def/ghi";
  show_tokens "/abc/**def/";
  show_tokens "/abc/**def/ghi";
  [%expect
    {|
    [*"*"]
    ["abc"; *"*"]
    Path wildcard must be last
    Path wildcard must be last
    Path wildcard must be just '**'
    Path wildcard must be just '**'
    Path wildcard must be just '**'
    Path wildcard must be just '**' |}]

(* Transfer a Dream session cookie from a response to a request. This function
   helps testing Dream sessions.*)
let forward_session_cookie (response : Dream.response) (request : Dream.request)
    =
  match Dream.header response "Set-Cookie" with
  | None -> ()
  | Some payload ->
    ignore
    @@ Str.search_forward (Str.regexp {|\(dream.session=.+\)?;|}) payload 0;
    let session_cookie = Str.matched_group 1 payload in
    Dream.set_header request "Cookie" session_cookie

let%expect_test _ =
  let print_headers message =
    Dream.all_headers message
    |> List.iter (fun (k, v) -> Printf.printf "%s %s\n" k v)
  in
  let resp = Dream.response "testing" in
  Dream.set_cookie ~encrypt:false resp
    (Dream.request "first req")
    "dream.session" "abc";
  print_headers resp;
  let req = Dream.request "second req" in
  forward_session_cookie resp req;
  print_headers req;
  match Dream.cookie ~decrypt:false req "dream.session" with
  | None -> Printf.printf "Failed\n"
  | Some x ->
    Printf.printf "%s\n" x;
    [%expect
      {|
    Set-Cookie dream.session=abc; Path=/; HttpOnly; SameSite=Lax
    Cookie dream.session=abc; Path=/; HttpOnly
    abc |}]

(* Simulate a request to a given target, execute the router, print info about
   the response and return it. If a Dream response is also given, the simulated
   request should contain the same Dream session cookie. *)
let show_response
    ?(prefix = "/") ?(method_ = `GET) ?(response = None) target router =
  try
    let request = Dream.request ~method_ ~target "" in
    (match response with
    | None -> ()
    | Some r -> forward_session_cookie r request);
    request |> Dream.test ~prefix router |> fun response ->
    let body =
      Dream.client_stream response
      |> Obj.magic
         (* TODO Needs to be replaced by exposing read_until_close
                         as a function on abstract streams. *)
      |> Dream_pure.Stream.read_until_close
      |> Lwt_main.run
    in
    let status = Dream.status response in
    Printf.printf "Response: %i %s\n"
      (Dream.status_to_int status)
      (Dream.status_to_string status);
    if body <> "" then
      Printf.printf "%s\n" body
    else
      ();
    response
  with Failure message ->
    print_endline message;
    raise (Failure message)

(* Simulate a request to a given target, execute the router, print info about
   the response and return it. This is a simpler version of "show_response". *)
let show ?(prefix = "/") ?(method_ = `GET) target router =
  try ignore @@ show_response ~prefix ~method_ target router with _ -> ()

(* Basic router tests. *)

let%expect_test _ =
  show "/" @@ Dream.router [];
  [%expect {| Response: 404 Not Found |}]

let%expect_test _ =
  let location_of handler =
    let request = Dream.request ~target:"/prefix/start" "" in
    let response =
      request
      |> Dream.test ~prefix:"/prefix"
           (Dream.router [Dream.get "/start" handler])
    in
    match Dream.header response "Location" with
    | Some location -> Printf.printf "%s\n" location
    | None -> Printf.printf "No Location header\n"
  in
  let redirect location =
    location_of (fun request -> Dream.redirect request location)
  in

  (* Absolute-path references are relative to the application root, so they are
     prefixed. The rest of the reference is preserved byte-for-byte. *)
  redirect "/";
  redirect "/next?x=1#top";
  redirect "/foo%2Fbar?x=%2F#f";
  (* A path that happens to start with the prefix string is still relative to
     the application root, so it gets the prefix too. *)
  redirect "/prefix";
  redirect "/prefix/";
  redirect "/prefix/already-prefixed?x=1";
  (* Absolute and relative references already resolve correctly or point
     outside the application, so they are left alone. *)
  redirect "https://example.com/next";
  redirect "//example.com/next";
  redirect "mailto:alice@example.com";
  redirect "next";
  redirect "../next";
  redirect "?x=1";
  redirect "#top";

  (* Characters that cannot appear in a URI reference are percent-encoded, so
     a [Location] cannot break out of its header line or carry invalid bytes.
     Control characters are data here and become ordinary percent escapes. *)
  redirect "/a b?q=c d#e f";
  redirect "/caf\xc3\xa9";
  redirect "/a\\b{c}|d^e`f\"g<h>i";
  redirect "/a\r\nX-Injected: yes";
  redirect "/a\x00b\x7f";

  (* A [Location] header set directly, e.g. on a [201 Created] response, is also
     translated, not just the ones produced by [Dream.redirect]. *)
  location_of (fun _ ->
      Dream.respond ~status:`Created ~headers:[("Location", "/thing")] "");

  [%expect
    {|
    /prefix/
    /prefix/next?x=1#top
    /prefix/foo%2Fbar?x=%2F#f
    /prefix/prefix
    /prefix/prefix/
    /prefix/prefix/already-prefixed?x=1
    https://example.com/next
    //example.com/next
    mailto:alice@example.com
    next
    ../next
    ?x=1
    #top
    /prefix/a%20b?q=c%20d#e%20f
    /prefix/caf%C3%A9
    /prefix/a%5Cb%7Bc%7D%7Cd%5Ee%60f%22g%3Ch%3Ei
    /prefix/a%0D%0AX-Injected:%20yes
    /prefix/a%00b%7F
    /prefix/thing |}]

let%expect_test _ =
  (* A root or empty site prefix must leave [Location] values untouched. In
     particular, ["/next"] must not become ["//next"]. *)
  let location_of prefix =
    let request = Dream.request ~target:"/start" "" in
    let response =
      request
      |> Dream.test ~prefix
           (Dream.router
              [
                Dream.get "/start" (fun request ->
                    Dream.redirect request "/next");
              ])
    in
    match Dream.header response "Location" with
    | Some location -> Printf.printf "%S -> %s\n" prefix location
    | None -> Printf.printf "%S -> No Location header\n" prefix
  in
  location_of "/";
  location_of "";
  [%expect {|
    "/" -> /next
    "" -> /next |}]

let%expect_test _ =
  show "/" @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/abc" @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "foo")];
  [%expect {| Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc" @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/abc/"
  @@ Dream.router [Dream.get "/abc/" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/abc"
  @@ Dream.router
       [
         Dream.get "/abc" (fun _ -> Dream.respond "foo");
         Dream.get "/def" (fun _ -> Dream.respond "bar");
       ];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/def"
  @@ Dream.router
       [
         Dream.get "/abc" (fun _ -> Dream.respond "foo");
         Dream.get "/def" (fun _ -> Dream.respond "bar");
       ];
  [%expect {|
    Response: 200 OK
    bar |}]

(* Router matches IRIs. *)
let%expect_test _ =
  show "/λ" @@ Dream.router [Dream.get "/λ" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/photos/s%C3%B6dermalm_pride/"
  @@ Dream.router
       [
         Dream.get "/photos/s%C3%B6dermalm_pride/" (fun _ ->
             Dream.respond "encoded");
         Dream.get "/photos/södermalm_pride/" (fun _ -> Dream.respond "decoded");
       ];
  [%expect {|
    Response: 200 OK
    decoded |}]

(* Router matches long paths, does not match prefixes, etc. *)

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router [Dream.get "/abc/def" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/abc"
  @@ Dream.router [Dream.get "/abc/def" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

(* Router distinguishes resources and directories. *)

let%expect_test _ =
  show "/abc" @@ Dream.router [Dream.get "/abc/" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc/" @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

(* Router respects methods. *)

let%expect_test _ =
  show ~method_:`POST "/abc"
  @@ Dream.router [Dream.post "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:(`Method "POST") "/abc"
  @@ Dream.router [Dream.post "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`POST "/abc"
  @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {| Response: 405 Method Not Allowed |}]

let%expect_test _ =
  show "/abc" @@ Dream.router [Dream.post "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {| Response: 405 Method Not Allowed |}]

(* Briefly test all the other methods. *)

let%expect_test _ =
  show ~method_:`PUT "/abc"
  @@ Dream.router [Dream.put "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`DELETE "/abc"
  @@ Dream.router [Dream.delete "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`HEAD "/abc"
  @@ Dream.router [Dream.head "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {| Response: 200 OK |}]

(* A HEAD request with no HEAD route falls back to the matching GET route, and
   the body is stripped (RFC 9110 Section 9.3.2). *)
let%expect_test _ =
  show ~method_:`HEAD "/abc"
  @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK |}]

(* The stripped HEAD response still carries Content-Length equal to the length
   of the body the GET request would have returned. *)
let%expect_test _ =
  let response =
    show_response ~method_:`HEAD "/abc"
    @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foobar")]
  in
  Printf.printf "Content-Length: %s\n"
    (match Dream.header response "Content-Length" with
    | Some value -> value
    | None -> "(absent)");
  [%expect {|
    Response: 200 OK
    Content-Length: 6 |}]

(* A Content-Length supplied by the GET response is preserved. *)
let%expect_test _ =
  let response =
    show_response ~method_:`HEAD "/abc"
    @@ Dream.router
         [
           Dream.get "/abc" (fun _ ->
               Dream.respond ~headers:[("Content-Length", "99")] "foo");
         ]
  in
  Printf.printf "Content-Length: %s\n"
    (match Dream.header response "Content-Length" with
    | Some value -> value
    | None -> "(absent)");
  [%expect {|
    Response: 200 OK
    Content-Length: 99 |}]

(* The HEAD fallback preserves per-response message fields set by the GET
   handler. *)
let%expect_test _ =
  let field = Dream.new_field () in
  let response =
    show_response ~method_:`HEAD "/abc"
    @@ Dream.router
         [
           Dream.get "/abc" (fun _ ->
               let%lwt response = Dream.respond "foo" in
               Dream.set_field response field "kept";
               Lwt.return response);
         ]
  in
  Printf.printf "Field: %s\n"
    (match Dream.field response field with
    | Some value -> value
    | None -> "(missing)");
  [%expect {|
    Response: 200 OK
    Field: kept |}]

(* The HEAD fallback also matches GET routes inside scopes, including path
   parameters and wildcards. *)
let%expect_test _ =
  let response =
    show_response ~method_:`HEAD "/api/123/rest/of/path"
    @@ Dream.router
         [
           Dream.scope "/api" []
             [
               Dream.get "/:id/**" (fun request ->
                   Dream.respond (Dream.param request "id"));
             ];
         ]
  in
  Printf.printf "Content-Length: %s\n"
    (match Dream.header response "Content-Length" with
    | Some value -> value
    | None -> "(absent)");
  [%expect {|
    Response: 200 OK
    Content-Length: 3 |}]

(* The GET handler observes a HEAD request, not a rewritten GET request, and
   middleware outside the router also still sees HEAD. *)
let%expect_test _ =
  let handler_method = ref None in
  let middleware_method = ref None in
  let router =
    Dream.router
      [
        Dream.get "/abc" (fun request ->
            handler_method := Some (Dream.method_ request);
            Dream.respond "foo");
      ]
  in
  let app request =
    let%lwt response = router request in
    middleware_method := Some (Dream.method_ request);
    Lwt.return response
  in
  let request = Dream.request ~method_:`HEAD ~target:"/abc" "" in
  ignore (Dream.test app request);
  let show = function
    | Some method_ -> Dream.method_to_string method_
    | None -> "(not set)"
  in
  Printf.printf "Handler method: %s\n" (show !handler_method);
  Printf.printf "Middleware method: %s\n" (show !middleware_method);
  [%expect {|
    Handler method: HEAD
    Middleware method: HEAD |}]

(* Closing the GET response's stream stops a streaming producer instead of
   leaving it blocked on a stream that is no longer forwarded. *)
let%expect_test _ =
  let producer = ref "pending" in
  let response =
    show_response ~method_:`HEAD "/stream"
    @@ Dream.router
         [
           Dream.get "/stream" (fun _ ->
               Dream.stream (fun stream ->
                   Lwt.catch
                     (fun () ->
                       let%lwt () = Dream.write stream "hello" in
                       producer := "sent";
                       Lwt.return_unit)
                     (function
                       | End_of_file ->
                         producer := "closed";
                         Lwt.return_unit
                       | exn ->
                         producer := Printexc.to_string exn;
                         Lwt.return_unit)));
         ]
  in
  ignore response;
  Lwt_main.run (Lwt.pause ());
  Lwt_main.run (Lwt.pause ());
  Printf.printf "Producer: %s\n" !producer;
  [%expect {|
    Response: 200 OK
    Producer: closed |}]

(* Run [f], printing any exception that reaches Lwt's async exception hook,
   where Dream would log it as an error. *)
let with_async_exceptions_printed f =
  let previous_hook = !Lwt.async_exception_hook in
  (Lwt.async_exception_hook :=
     fun exn -> Printf.printf "Async exception: %s\n" (Printexc.to_string exn));
  Fun.protect f ~finally:(fun () -> Lwt.async_exception_hook := previous_hook)

(* A streaming producer that does not handle [End_of_file] itself stops
   silently on HEAD: the dropped body is not reported as an error. *)
let%expect_test _ =
  with_async_exceptions_printed (fun () ->
      ignore
      @@ show_response ~method_:`HEAD "/stream"
      @@ Dream.router
           [
             Dream.get "/stream" (fun _ ->
                 Dream.stream (fun stream ->
                     let%lwt () = Dream.write stream "hello" in
                     Dream.flush stream));
           ];
      Lwt_main.run (Lwt.pause ());
      Lwt_main.run (Lwt.pause ()));
  [%expect {|
    Response: 200 OK |}]

(* Other exceptions from the producer are still reported. *)
let%expect_test _ =
  with_async_exceptions_printed (fun () ->
      ignore
      @@ show_response ~method_:`HEAD "/stream"
      @@ Dream.router
           [
             Dream.get "/stream" (fun _ ->
                 Dream.stream (fun _ -> failwith "producer failed"));
           ];
      Lwt_main.run (Lwt.pause ());
      Lwt_main.run (Lwt.pause ()));
  [%expect
    {|
    Async exception: Failure("producer failed")
    Response: 200 OK |}]

(* A HEAD request given as [`Method "HEAD"] is handled like [`HEAD]. *)
let%expect_test _ =
  show ~method_:(`Method "HEAD") "/abc"
  @@ Dream.router [Dream.get "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK |}]

(* An explicit HEAD route takes precedence over the GET fallback, regardless of
   route order. Its body is suppressed like any other HEAD response. *)
let%expect_test _ =
  show ~method_:`HEAD "/abc"
  @@ Dream.router
       [
         Dream.get "/abc" (fun _ -> Dream.respond "from-get");
         Dream.head "/abc" (fun _ -> Dream.respond "from-head");
       ];
  [%expect {|
    Response: 200 OK |}]

(* Which handler answers GET and HEAD requests to [target]. *)
let show_handlers target routes =
  let handler name _ = Dream.respond ~headers:[("X-Handler", name)] name in
  let app = Dream.router (routes handler) in
  [`GET; `HEAD]
  |> List.iter (fun method_ ->
      let response = Dream.test app (Dream.request ~method_ ~target "") in
      Printf.printf "%s -> %s\n"
        (Dream.method_to_string method_)
        (Option.value ~default:"(404)" (Dream.header response "X-Handler")))

(* An explicit HEAD route wins even when listed after the GET route. *)
let%expect_test _ =
  show_handlers "/abc" (fun handler ->
      [Dream.get "/abc" (handler "get"); Dream.head "/abc" (handler "head")]);
  [%expect {|
    GET -> get
    HEAD -> head |}]

(* Without a HEAD route, HEAD goes where GET goes: an earlier GET route beats a
   later catch-all [any] route... *)
let%expect_test _ =
  show_handlers "/abc" (fun handler ->
      [Dream.get "/abc" (handler "get"); Dream.any "/**" (handler "any")]);
  [%expect {|
    GET -> get
    HEAD -> get |}]

(* ...and an earlier [any] route beats a later GET route. *)
let%expect_test _ =
  show_handlers "/abc" (fun handler ->
      [Dream.any "/**" (handler "any"); Dream.get "/abc" (handler "get")]);
  [%expect {|
    GET -> any
    HEAD -> any |}]

(* An explicit HEAD route also wins over an earlier [any] route. *)
let%expect_test _ =
  show_handlers "/abc" (fun handler ->
      [Dream.any "/**" (handler "any"); Dream.head "/abc" (handler "head")]);
  [%expect {|
    GET -> any
    HEAD -> head |}]

(* The same holds inside scopes. *)
let%expect_test _ =
  show_handlers "/api/abc" (fun handler ->
      [
        Dream.scope "/api" [] [Dream.get "/abc" (handler "get")];
        Dream.any "/**" (handler "any");
      ]);
  [%expect {|
    GET -> get
    HEAD -> get |}]

(* The fallback does not invent routes: HEAD still 404s when there is no GET
   route for the path either. *)
let%expect_test _ =
  show ~method_:`HEAD "/abc"
  @@ Dream.router [Dream.get "/def" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

let%expect_test _ =
  show ~method_:`CONNECT "/abc"
  @@ Dream.router [Dream.connect "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`OPTIONS "/abc"
  @@ Dream.router [Dream.options "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`TRACE "/abc"
  @@ Dream.router [Dream.trace "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~method_:`PATCH "/abc"
  @@ Dream.router [Dream.patch "/abc" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

(* Router matches and sets variables. *)

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router [Dream.get "/abc/:x" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/abc/"
  @@ Dream.router [Dream.get "/abc/:x" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/:x" (fun request ->
             Dream.respond (Dream.param request "x"));
       ];
  [%expect {|
    Response: 200 OK
    def |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.get "/abc/:x/:y" (fun request ->
             Dream.respond (Dream.param request "x" ^ Dream.param request "y"));
       ];
  [%expect {|
    Response: 200 OK
    defghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router [Dream.get "/abc/:x" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/def" (fun request ->
             Dream.respond (Dream.param request "x"));
       ];
  [%expect {|
    Dream.param: missing path parameter "x" |}]

let%expect_test _ =
  ( show "/" @@ fun request ->
    ignore (Dream.param request "x");
    Dream.empty `Not_Found );
  [%expect {| Dream.param: missing path parameter "x" |}]

(* Router respects site prefix. *)

(* TODO These two tests are currently broken due to missing site prefix
   handling while it is rebuilt. *)
(*
let%expect_test _ =
  show ~prefix:"/abc" "/abc/def" @@ Dream.router [
    Dream.get "/def" (fun _ -> Dream.respond "foo");
  ];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show ~prefix:"/abc" "/def" @@ Dream.router [
    Dream.get "/def" (fun _ -> Dream.respond "foo");
  ];
  [%expect {|
    Response: 502 Bad Gateway |}]

let%expect_test _ =
  show ~prefix:"/abc/def" "/abc" @@ Dream.router [
    Dream.get "/def" (fun _ -> Dream.respond "foo");
  ];
  [%expect {|
    Response: 502 Bad Gateway |}]

let%expect_test _ =
  show ~prefix:"/abc/def" "/abc/def/ghi" @@ Dream.router [
    Dream.get "/ghi" (fun request ->
      Dream.respond (Dream.prefix request ^ " " ^ path request));
  ];
  [%expect {|
    Response: 200 OK
    /abc/def /ghi |}]
*)

(* The empty path "" is normalized to "/", both with and without prefix *)

let%expect_test _ =
  show ~prefix:"/" ""
  @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "root")];
  show ~prefix:"/" "/"
  @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "root")];
  show ~prefix:"/app" "/app"
  @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "root")];
  show ~prefix:"/app" "/app/"
  @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "root")];
  [%expect
    {|
    Response: 200 OK
    root
    Response: 200 OK
    root
    Response: 200 OK
    root
    Response: 200 OK
    root |}]

(* Site and wildcard prefixes are tracked independently. *)

let%expect_test _ =
  show ~prefix:"/app" "/app/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/**" (fun request ->
             Printf.ksprintf Dream.respond "site=%s wildcard=%s path=%s"
               (Dream.site_prefix request)
               (wildcard_prefix request) (path request));
       ];
  [%expect {|
    Response: 200 OK
    site=/app wildcard=/abc path=/def |}]

let%expect_test _ =
  show ~prefix:"/app" "/app/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/def" (fun request ->
             Printf.ksprintf Dream.respond "site=%s wildcard=%s path=%s"
               (Dream.site_prefix request)
               (wildcard_prefix request) (path request));
       ];
  [%expect {|
    Response: 200 OK
    site=/app wildcard=/ path=/abc/def |}]

let%expect_test _ =
  show ~prefix:"/app" "/app/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/:x/**" (fun request ->
                 Printf.ksprintf Dream.respond "site=%s wildcard=%s path=%s"
                   (Dream.site_prefix request)
                   (wildcard_prefix request) (path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    site=/app wildcard=/abc/def path=/ghi |}]

let%expect_test _ =
  show ~prefix:"/app" "/app/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    /app/abc /def |}]

(* Direct subsites work. *)

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/def" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    / /abc/def |}]

let%expect_test _ =
  show "/def/abc"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/def" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/def" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
         Dream.get "/abc/ghi" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    / /abc/ghi |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.scope "/:x" []
           [
             Dream.get "/def" (fun request ->
                 Dream.respond (Dream.param request "x"));
           ];
       ];
  [%expect {|
    Response: 200 OK
    abc |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.scope "/:x" []
           [
             Dream.get "/:x" (fun request ->
                 Dream.respond (Dream.param request "x"));
           ];
       ];
  [%expect {|
    Response: 200 OK
    def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.scope "/abc"
           [
             (fun next_handler request ->
               print_endline "foo";
               next_handler request);
             (fun next_handler request ->
               print_endline "bar";
               next_handler request);
           ]
           [
             Dream.get "/def" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    foo
    bar
    Response: 200 OK
    / /abc/def |}]

let%expect_test _ =
  let pipeline_1 =
    Dream.pipeline
      [
        (fun next_handler request ->
          print_endline "foo";
          next_handler request);
        (fun next_handler request ->
          print_endline "bar";
          next_handler request);
      ]
  in

  let pipeline_2 =
    Dream.pipeline
      [
        (fun next_handler request ->
          print_endline "baz";
          next_handler request);
        (fun next_handler request ->
          print_endline "lel";
          next_handler request);
      ]
  in

  show "/abc/def"
  @@ Dream.router
       [
         Dream.scope "/abc" [pipeline_1]
           [
             Dream.scope "/def" [pipeline_2]
               [Dream.get "" (fun _ -> Dream.respond "wat")];
           ];
       ];
  [%expect {|
    foo
    bar
    baz
    lel
    Response: 200 OK
    wat |}]

(* Router applies middlewares. *)

let%expect_test _ =
  let pipeline =
    Dream.pipeline
      [
        (fun next_handler request ->
          print_endline "foo";
          next_handler request);
        (fun next_handler request ->
          print_endline "bar";
          next_handler request);
      ]
  in

  show "/abc"
  @@ Dream.router
       [
         Dream.scope "/" [pipeline]
           [Dream.get "/abc" (fun _ -> Dream.respond "baz")];
       ];
  [%expect {|
    foo
    bar
    Response: 200 OK
    baz |}]

let%expect_test _ =
  show "/"
  @@ Dream.router
       [
         Dream.scope "/"
           [
             (fun next_handler request ->
               print_endline "foo";
               next_handler request);
             (fun next_handler request ->
               print_endline "bar";
               next_handler request);
           ]
           [Dream.get "/abc" (fun _ -> Dream.respond "baz")];
       ];
  [%expect {|
    Response: 404 Not Found |}]

(* We want to check if different session backends are working properly with
   "Dream.scope". *)
let%expect_test _ =
  let session_field = "testfield" in
  let app session_backend session_value =
    Dream.router
      [
        Dream.scope "/" [session_backend]
          [
            Dream.get "/abc" (fun req ->
                let%lwt () =
                  Dream.set_session_field req session_field session_value
                in
                Dream.respond "baz");
            Dream.get "/def" (fun req ->
                Dream.respond
                  (match Dream.session_field req session_field with
                  | None -> "No value in the session"
                  | Some x -> x));
          ];
      ]
  in
  let simulate_and_check app_with_session =
    let resp_abc = show_response "/abc" app_with_session in
    ignore @@ show_response ~response:(Some resp_abc) "/def" app_with_session
  in
  simulate_and_check (app Dream.cookie_sessions "100");
  [%expect
    {|
            Response: 200 OK
            baz
            Response: 200 OK
            100 |}];
  simulate_and_check (app (Dream.memory_sessions ()) "999");
  [%expect
    {|
            Response: 200 OK
            baz
            Response: 200 OK
            999 |}]

(* Router sequence works. *)

(* let%expect_test _ =
  show "/abc/def" @@ Dream.pipeline [
    Dream.router [
      Dream.get "/abc/ghi" (fun _ -> Dream.respond "first");
    ];
    Dream.router [
      Dream.get "/abc/def" (fun _ -> Dream.respond "second");
    ];
  ];
  [%expect {|
    Response: 200 OK
    second |}] *)

(* Wildcard routes. *)

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc /def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    / /abc/def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    / /abc/def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/def/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {| Response: 404 Not Found |}]

let%expect_test _ =
  show "/abc/def/"
  @@ Dream.router
       [
         Dream.get "/abc/def/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc/def / |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.get "/abc/def/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc/def /ghi |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.post "/abc/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {| Response: 405 Method Not Allowed |}]

let%expect_test _ =
  show ~method_:`POST "/abc/def"
  @@ Dream.router
       [
         Dream.post "/abc/**" (fun request ->
             Dream.respond (Dream.prefix request ^ " " ^ path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc /def |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/def/**" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    /abc/def /ghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/**" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    /abc /def/ghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "**" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    /abc /def/ghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc/def" []
           [
             Dream.get "**" (fun request ->
                 Dream.respond (Dream.prefix request ^ " " ^ path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    /abc/def /ghi |}]

(* Wildcard works with params. *)

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.get "/:x/**" (fun request ->
             Printf.ksprintf Dream.respond "%s %s %s" (Dream.prefix request)
               (Dream.param request "x") (path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc abc /def/ghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.get "/abc/:x/**" (fun request ->
             Printf.ksprintf Dream.respond "%s %s %s" (Dream.prefix request)
               (Dream.param request "x") (path request));
       ];
  [%expect {|
    Response: 200 OK
    /abc/def def /ghi |}]

let%expect_test _ =
  show "/abc/def/ghi"
  @@ Dream.router
       [
         Dream.scope "/abc" []
           [
             Dream.get "/:x/**" (fun request ->
                 Printf.ksprintf Dream.respond "%s %s %s" (Dream.prefix request)
                   (Dream.param request "x") (path request));
           ];
       ];
  [%expect {|
    Response: 200 OK
    /abc/def def /ghi |}]

(* Routers can be nested indirectly. *)

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/abc/**" (fun request ->
             request
             |> Dream.router
                  [
                    Dream.get "/def" (fun request ->
                        Dream.respond (Dream.prefix request ^ " " ^ path request));
                  ]);
       ];
  [%expect {|
    Response: 200 OK
    /abc /def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/:x/**" (fun request ->
             request
             |> Dream.router
                  [
                    Dream.get "/:y" (fun request ->
                        Printf.ksprintf Dream.respond "%s %s %s %s"
                          (Dream.prefix request) (Dream.param request "x")
                          (Dream.param request "y") (path request));
                  ]);
       ];
  [%expect {|
    Response: 200 OK
    /abc abc def /def |}]

let%expect_test _ =
  show "/abc/def"
  @@ Dream.router
       [
         Dream.get "/:x/**" (fun request ->
             request
             |> Dream.router
                  [
                    Dream.get "/:x" (fun request ->
                        Printf.ksprintf Dream.respond "%s %s %s"
                          (Dream.prefix request) (Dream.param request "x")
                          (path request));
                  ]);
       ];
  [%expect {|
    Response: 200 OK
    /abc def /def |}]

let%expect_test _ =
  show ~prefix:"/app" "/app/outer/one/inner/two/rest"
  @@ Dream.router
       [
         Dream.get "/outer/:x/**" (fun request ->
             request
             |> Dream.router
                  [
                    Dream.get "/inner/:y/**" (fun request ->
                        Printf.ksprintf Dream.respond
                          "site=%s wildcard=%s x=%s y=%s path=%s"
                          (Dream.site_prefix request)
                          (wildcard_prefix request) (Dream.param request "x")
                          (Dream.param request "y") (path request));
                  ]);
       ];
  [%expect
    {|
    Response: 200 OK
    site=/app wildcard=/outer/one/inner/two x=one y=two path=/rest |}]

(* It's possible to match OPTIONS *. *)

let%expect_test _ =
  show ~method_:`OPTIONS "*"
  @@ Dream.router [Dream.options "*" (fun _ -> Dream.respond "matched")];
  [%expect {|
    Response: 200 OK
    matched |}]

(* no_route. *)

let%expect_test _ =
  show "/" @@ Dream.router [Dream.no_route];
  [%expect {| Response: 404 Not Found |}]

let%expect_test _ =
  show "/"
  @@ Dream.router [Dream.no_route; Dream.get "/" (fun _ -> Dream.respond "foo")];
  [%expect {|
    Response: 200 OK
    foo |}]

let%expect_test _ =
  show "/"
  @@ Dream.router [Dream.get "/" (fun _ -> Dream.respond "foo"); Dream.no_route];
  [%expect {|
    Response: 200 OK
    foo |}]

(* Duplicate parameter names. *)

(* Origin: Go src/net/http/pattern_test.go, L150, at
   https://github.com/golang/go/blob/5e9534e62225b2f58f3b4b3d410e63f29f6566f5/src/net/http/pattern_test.go#L150:
   duplicate wildcard names are rejected ("/a/{x}/b/{x...}"). *)
let%expect_test _ =
  show_tokens "/a/:x/b/:x";
  (* Registration rejects the pattern: [Dream.get] parses it, so the failure
     is raised while the route list is built, before any request exists. *)
  begin try
    let _router =
      Dream.router [Dream.get "/a/:x/b/:x" (fun _ -> Dream.respond "")]
    in
    ()
  with Failure message -> print_endline message
  end;
  [%expect
    {|
    Duplicate path parameter name 'x' in '/a/:x/b/:x'
    Duplicate path parameter name 'x' in '/a/:x/b/:x' |}]
