(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

(* Cases of Dream.from_filesystem, the default loader of Dream.static, adapted
   from the test suites of other web frameworks: dotfiles and symlinks.
   Expectations record Dream's current behavior; "Upstream:" comments note
   where the sources expect something different. Each test starts with an
   "Origin:" comment naming the upstream test and line it comes from, or saying
   that it was added for Dream.

   Sources (cases adapted, not code copied):

   - pillarjs/send, test/send.js (MIT)
     https://github.com/pillarjs/send/blob/4d246b3429f3ea44bb3a3193ef30d4497400f8ef/test/send.js
   - expressjs/serve-static, test/test.js (MIT)
     https://github.com/expressjs/serve-static/blob/6e3606f2892df213e8fa738b51a36ba711e86ce8/test/test.js
   - Starlette, tests/test_staticfiles.py (BSD-3-Clause)
     https://github.com/Kludex/starlette/blob/63d868e1b89063fa1059dafe239e41f924c33805/tests/test_staticfiles.py *)

let () = ignore Initialize.require

(* A temporary directory holding the root [www], with dotfiles, a directory,
   and symlinks that stay inside the root or leave it for [outside]. *)

let write path contents =
  let channel = open_out_bin path in
  output_string channel contents;
  close_out channel

let rec remove path =
  match (Unix.lstat path).st_kind with
  | Unix.S_DIR ->
    Array.iter
      (fun entry -> remove (Filename.concat path entry))
      (Sys.readdir path);
    Unix.rmdir path
  | _ -> Unix.unlink path

let with_fixture f =
  let base =
    Filename.concat
      (Filename.get_temp_dir_name ())
      (Printf.sprintf "dream-from-filesystem-%i-%i" (Unix.getpid ())
         (Random.State.bits (Random.State.make_self_init ())))
  in
  let in_base name = Filename.concat base name in
  Unix.mkdir base 0o700;
  List.iter
    (fun dir -> Unix.mkdir (in_base dir) 0o700)
    ["www"; "www/.mine"; "www/dir"; "outside"; "outside/html"];
  List.iter
    (fun (file, contents) -> write (in_base file) contents)
    [
      ("www/name.txt", "name");
      ("www/.hidden.txt", "hidden");
      ("www/.hidden", "hidden");
      ("www/.env", "SECRET=1");
      ("www/.mine/name.txt", "mine");
      ("www/dir/index.html", "index");
      ("outside/index.html", "outside");
      ("outside/html/page.html", "page");
    ];
  Unix.symlink (in_base "outside/index.html") (in_base "www/index.html");
  Unix.symlink (in_base "outside/html") (in_base "www/html");
  Unix.symlink "name.txt" (in_base "www/link.txt");
  Unix.symlink "dir" (in_base "www/alias");
  Unix.symlink "www" (in_base "current");
  Fun.protect
    ~finally:(fun () -> remove base)
    (fun () -> f (in_base "www") (in_base "current"))

let serve ?loader root target =
  let app = Dream.router [Dream.get "/static/**" (Dream.static ?loader root)] in
  let response = Dream.test app (Dream.request ~target "") in
  let label =
    if String.length target <= 40 then
      target
    else
      Printf.sprintf "%s... (%i bytes)" (String.sub target 0 20)
        (String.length target)
  in
  match Dream.status_to_int (Dream.status response) with
  | 200 ->
    let body = Lwt_main.run (Dream.body response) in
    Printf.printf "%-28S 200 %S\n" label body
  | n -> Printf.printf "%-28S %i\n" label n

(* Origin: pillarjs/send test/send.js, L941, L947 and L972, and
   expressjs/serve-static test/test.js, L130. *)
let%expect_test _ =
  with_fixture (fun root _ ->
      serve root "/static/.hidden.txt";
      serve root "/static/.mine/name.txt";
      serve root "/static/.nothere";
      serve root "/static/.hidden";
      let loader = Dream.from_filesystem ~dotfiles:false in
      serve ~loader root "/static/.hidden.txt";
      serve ~loader root "/static/.mine/name.txt";
      serve ~loader root "/static/.hidden";
      serve ~loader root "/static/name.txt");
  [%expect
    {|
    "/static/.hidden.txt"        200 "hidden"
    "/static/.mine/name.txt"     200 "mine"
    "/static/.nothere"           404
    "/static/.hidden"            200 "hidden"
    "/static/.hidden.txt"        404
    "/static/.mine/name.txt"     404
    "/static/.hidden"            404
    "/static/name.txt"           200 "name" |}]
(* Upstream (send, serve-static): dotfiles are ignored by default (404), or
   denied (403), but files in a dot-directory are served. actix hides them too;
   Plug and Starlette serve them. No action: Dream serves dotfiles by default,
   and ~dotfiles:false hides them all, files in a dot-directory included
   (#505). *)

(* Origin: not from an upstream suite; added for Dream. *)
let%expect_test _ =
  with_fixture (fun root _ ->
      serve root "/static/name.txt";
      serve root "/static/.env";
      serve root "/static/dir";
      serve root "/static/dir/";
      serve root "/static/name.txt/");
  [%expect
    {|
    "/static/name.txt"           200 "name"
    "/static/.env"               200 "SECRET=1"
    "/static/dir"                404
    "/static/dir/"               404
    "/static/name.txt/"          404 |}]

(* Origin: Starlette tests/test_staticfiles.py, L491 (a path below a file) and
   test_staticfiles_filename_too_long (L506). *)
let%expect_test _ =
  with_fixture (fun root _ ->
      serve root "/static/name.txt/foo";
      serve root ("/static/" ^ String.make 5000 'a' ^ ".txt"));
  [%expect
    {|
    "/static/name.txt/foo"       404
    "/static/aaaaaaaaaaaa... (5012 bytes)" 404 |}]

(* Origin: Starlette tests/test_staticfiles.py,
   test_staticfiles_follows_symlinks (L540) and
   test_staticfiles_follows_symlink_directories (L561). Upstream enables
   follow_symlink=True and expects 200, as ~confine:false gives here. By
   default, Dream refuses a symlink that resolves outside the root, as
   Starlette's code does. *)
let%expect_test _ =
  with_fixture (fun root _ ->
      serve root "/static/index.html";
      serve root "/static/html/page.html";
      let loader = Dream.from_filesystem ~confine:false in
      serve ~loader root "/static/index.html";
      serve ~loader root "/static/html/page.html");
  [%expect
    {|
    "/static/index.html"         404
    "/static/html/page.html"     404
    "/static/index.html"         200 "outside"
    "/static/html/page.html"     200 "page" |}]

(* Origin: not from an upstream suite; added for Dream. Symlinks that stay
   inside the root, and a root that is itself a symlink. *)
let%expect_test _ =
  with_fixture (fun root current ->
      serve root "/static/link.txt";
      serve root "/static/alias/index.html";
      serve current "/static/name.txt";
      serve current "/static/link.txt");
  [%expect
    {|
    "/static/link.txt"           200 "name"
    "/static/alias/index.html"   200 "index"
    "/static/name.txt"           200 "name"
    "/static/link.txt"           200 "name" |}]

(* Origin: not from an upstream suite; added for Dream. Dream.from_filesystem
   called directly, with a path that Dream.static would have refused. *)
let%expect_test _ =
  with_fixture (fun root _ ->
      let request = Dream.request "" in
      let status loader path =
        Dream.test (loader root path) request
        |> Dream.status
        |> Dream.status_to_int
        |> Printf.printf "%-24S %i\n" path
      in
      status Dream.from_filesystem "../outside/index.html";
      status Dream.from_filesystem "dir/../name.txt";
      status (Dream.from_filesystem ~confine:false) "../outside/index.html");
  [%expect
    {|
    "../outside/index.html"  404
    "dir/../name.txt"        200
    "../outside/index.html"  200 |}]
