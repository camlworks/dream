(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

module Conditional = Dream__server.Conditional
module Formats = Dream_pure.Formats
module Message = Dream_pure.Message
module Method = Dream_pure.Method
module Router = Dream__server.Router
module Stream = Dream_pure.Stream

(* TODO Not at all efficient; can at least stream the file, maybe even cache. *)
(* TODO Also mind newlines on Windows. *)
(* TODO NOTE Using Lwt_io because it has a nice "read the whole thing"
   function. *)

(* A NUL byte terminates a path string in the C library, so the file system
   would open a prefix of the path while the MIME lookup would use the full
   path. Reject it instead of letting the two disagree. *)
let has_nul string = String.contains string '\000'

let mime_lookup filename =
  let content_type =
    match Magic_mime.lookup filename with
    | "text/html" -> Formats.text_html
    | content_type -> content_type
  in
  [("Content-Type", content_type)]

(* A strong ETag derived from the file's contents, so that a redeploy that
   rewrites a file without changing it (same bytes, new mtime) still validates.
   The file is already fully read into memory, so hashing it is cheap relative to
   the read. *)
let etag content =
  Printf.sprintf "\"%s\"" Digestif.SHA256.(to_hex (digest_string content))

let is_separator c = c = '/' || (Sys.win32 && c = '\\')

(* A segment of [path] starts with a dot: [.env], or [.git/config]. *)
let has_dotfile path =
  let path =
    if Sys.win32 then
      String.map (fun c -> if c = '\\' then '/' else c) path
    else
      path
  in
  List.exists (String.starts_with ~prefix:".") (String.split_on_char '/' path)

(* [file], symlinks resolved, is below [local_root], symlinks resolved. A
   [local_root] that is itself a symlink is resolved too. Unix.realpath raises
   if [file] does not exist. It blocks, like the Unix.stat it adds to, but Lwt
   has no asynchronous version. *)
let is_confined local_root file =
  let root = Unix.realpath local_root in
  let file = Unix.realpath file in
  let length = String.length root in
  String.starts_with ~prefix:root file
  && String.length file > length
  && (is_separator file.[length]
     || (length > 0 && is_separator root.[length - 1]))

(* Only regular files are served. Reading a device such as /dev/zero whole
   would exhaust memory, and a FIFO would be served as whatever a writer sends,
   or as an empty file. A directory gives 404 as before. *)
let from_filesystem ?(dotfiles = true) ?(confine = true) local_root path _ =
  let file = Filename.concat local_root path in
  Lwt.catch
    (fun () ->
      if has_nul path then raise Not_found;
      if (not dotfiles) && has_dotfile path then raise Not_found;
      if confine && not (is_confined local_root file) then raise Not_found;
      let%lwt stats = Lwt_unix.stat file in
      if stats.Unix.st_kind <> Unix.S_REG then raise Not_found;
      Lwt_io.(with_file ~mode:Input file) (fun channel ->
          let%lwt content = Lwt_io.read channel in
          let last_modified =
            match Formats.to_http_date stats.Unix.st_mtime with
            | Some date -> [("Last-Modified", date)]
            | None -> []
          in
          let headers =
            mime_lookup path @ [("ETag", etag content)] @ last_modified
          in
          let response = Message.response ~headers Stream.empty Stream.null in
          Message.set_body response content;
          Lwt.return response))
    (fun _exn ->
      Message.response ~status:`Not_Found Stream.empty Stream.null |> Lwt.return)

(* TODO On Windows, should we also check for \ and drive letters? *)
(* TODO Not an efficient implementation at the moment. *)
let validate_path request =
  let path = Router.path request in

  let has_slash component = String.contains component '/' in
  let has_backslash component = String.contains component '\\' in
  let has_nul = List.exists has_nul path in
  let has_slash = List.exists has_slash path in
  let has_backslash = List.exists has_backslash path in
  let has_dot = List.exists (( = ) Filename.current_dir_name) path in
  let has_dotdot = List.exists (( = ) Filename.parent_dir_name) path in
  let has_empty = List.exists (( = ) "") path in
  let is_empty = path = [] in

  if
    has_slash
    || has_backslash
    || has_nul
    || has_dot
    || has_dotdot
    || has_empty
    || is_empty
  then
    None
  else
    let path = String.concat Filename.dir_sep path in
    if Filename.is_relative path then
      Some path
    else
      None

let static
    ?(loader =
      fun local_root path request -> from_filesystem local_root path request)
    local_root =
 fun request ->
  let method_ = Message.method_ request in
  if
    not (Method.methods_equal method_ `GET || Method.methods_equal method_ `HEAD)
  then
    Message.response ~status:`Not_Found Stream.empty Stream.null |> Lwt.return
  else
    match
      validate_path request
    with
    | None ->
      Message.response ~status:`Not_Found Stream.empty Stream.null |> Lwt.return
    | Some path ->
      let%lwt response = loader local_root path request in
      if not (Message.has_header response "Content-Type") then
        begin match
          Message.status response
        with
        | `OK
        | `Non_Authoritative_Information
        | `No_Content
        | `Reset_Content
        | `Partial_Content ->
          Message.add_header response "Content-Type" (Magic_mime.lookup path)
        | _ -> ()
      end;
      Conditional.respond request response
