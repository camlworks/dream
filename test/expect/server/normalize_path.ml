(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream. *)

let () = ignore Initialize.require

let router =
  Dream.router
    [
      Dream.get "/" (fun _ -> Dream.respond "root");
      Dream.get "/a/b" (fun _ -> Dream.respond "a/b");
      Dream.get "/two" (fun _ -> Dream.respond "two");
      Dream.get "/dir/" (fun _ -> Dream.respond "dir/");
      Dream.options "*" (fun _ -> Dream.respond "options-star");
    ]

(* Print the status, any [Location] header, and the body of whichever handler
   ran. *)
let print target response =
  let location =
    match Dream.header response "Location" with
    | Some location -> "  Location: " ^ location
    | None -> ""
  in
  let body = Lwt_main.run (Dream.body response) in
  Printf.printf "%-20s %i%s%s\n" target
    (Dream.status_to_int (Dream.status response))
    location
    (if body = "" then "" else "  " ^ body)

let show ?status ?trailing_slash ?(method_ = `GET) target =
  let app = Dream.normalize_path ?status ?trailing_slash @@ router in
  print target (Dream.test app (Dream.request ~method_ ~target ""))

(* Normalized paths reach the router unchanged. *)
let%expect_test _ =
  show "/";
  show "/a/b";
  show "/dir/";
  show "/missing";
  [%expect
    {|
    /                    200  root
    /a/b                 200  a/b
    /dir/                200  dir/
    /missing             404 |}]

(* Dot-segments are removed, also when percent-encoded, and ".." does not go
   above the root. A final "." or ".." leaves a trailing slash. *)
let%expect_test _ =
  show "/a/./b";
  show "/a/x/../b";
  show "/a/%2e%2e/a/b";
  show "/.%2e/two";
  show "/../a/b";
  show "/a/b/.";
  show "/a/b/..";
  [%expect
    {|
    /a/./b               301  Location: /a/b
    /a/x/../b            301  Location: /a/b
    /a/%2e%2e/a/b        301  Location: /a/b
    /.%2e/two            301  Location: /two
    /../a/b              301  Location: /a/b
    /a/b/.               301  Location: /a/b/
    /a/b/..              301  Location: /a/ |}]

(* Empty segments are removed. *)
let%expect_test _ =
  show "//";
  show "//two";
  show "/a//b";
  show "/dir//";
  show "/foo/../bar/./..//baz";
  [%expect
    {|
    //                   301  Location: /
    //two                301  Location: /two
    /a//b                301  Location: /a/b
    /dir//               301  Location: /dir/
    /foo/../bar/./..//baz 301  Location: /baz |}]

(* An encoded slash is data, so "a%2F..%2Fb" is one segment, not a
   dot-segment. *)
let%expect_test _ =
  show "/a%2F..%2Fb";
  [%expect {| /a%2F..%2Fb          404 |}]

(* The query string is kept. *)
let%expect_test _ =
  show "/a/x/../b?q=1";
  [%expect {| /a/x/../b?q=1        301  Location: /a/b?q=1 |}]

(* A redirecting trailing-slash policy is applied in the same redirect. *)
let%expect_test _ =
  show ~trailing_slash:`Redirect_drop "/a/x/../b/";
  show ~trailing_slash:`Redirect_drop "/two/";
  show ~trailing_slash:`Redirect_append "/dir/./x/..";
  show ~trailing_slash:`Redirect_append "/dir";
  show ~trailing_slash:`Redirect_append "/./dir";
  [%expect
    {|
    /a/x/../b/           301  Location: /a/b
    /two/                301  Location: /two
    /dir/./x/..          301  Location: /dir/
    /dir                 301  Location: /dir/
    /./dir               301  Location: /dir/ |}]

(* With `Drop or `Append, the redirect keeps the requested trailing slash; the
   policy rewrites the redirected request. *)
let%expect_test _ =
  show ~trailing_slash:`Drop "/two/";
  show ~trailing_slash:`Drop "/a/./b/";
  [%expect
    {|
    /two/                200  two
    /a/./b/              301  Location: /a/b/ |}]

(* ~status sets the redirect status. The asterisk-form target is passed on. *)
let%expect_test _ =
  show ~status:`Permanent_Redirect ~method_:`POST "/a/./b";
  show ~method_:`OPTIONS "*";
  [%expect
    {|
    /a/./b               308  Location: /a/b
    *                    200  options-star |}]

(* Inside a ** route, the prefix is kept, and ".." does not go above it. With
   `Redirect_drop, "/s/" keeps its slash, since it is the route's root. *)
let%expect_test _ =
  let app =
    Dream.router
      [
        Dream.get "/s/**"
          (Dream.normalize_path ~trailing_slash:`Redirect_drop
          @@ Dream.router [Dream.get "/x" (fun _ -> Dream.respond "x")]);
      ]
  in
  List.iter
    (fun target -> print target (Dream.test app (Dream.request ~target "")))
    ["/s/x"; "/s/a/../x"; "/s/../../x"; "/s//x"; "/s/./"; "/s/x/"];
  [%expect
    {|
    /s/x                 200  x
    /s/a/../x            301  Location: /s/x
    /s/../../x           301  Location: /s/x
    /s//x                301  Location: /s/x
    /s/./                301  Location: /s/
    /s/x/                301  Location: /s/x |}]
