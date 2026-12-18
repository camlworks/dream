(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream. *)

module Formats = Dream_pure.Formats
module Message = Dream_pure.Message
module Status = Dream_pure.Status

(* The router treats [/foo] and [/foo/] as distinct paths (see [Router] and
   [Formats.from_path]): [/foo] becomes [["foo"]] and [/foo/] becomes
   [["foo"; ""]]. That RFC-literal behavior is the framework default. This
   middleware lets an application pick a softer, uniform policy for the part of
   the site it is applied to. *)

let has_trailing_slash path =
  match List.rev path with
  | "" :: _ -> true
  | _ -> false

(* Build a redirect to the canonical form, preserving the query string. Inside
   a wildcard route, [Router.path] is only the part after the route's prefix,
   so the prefix is put back in front. *)
let redirect_to_canonical ?status request canonical_path =
  let status =
    match status with
    | Some status -> (status :> Status.redirection)
    | None -> `Moved_Permanently
  in
  let _path, query = Formats.split_target (Message.target request) in
  let location =
    let prefix = Router.wildcard_prefix_path request in
    let path = Formats.to_path (prefix @ canonical_path) in
    if query = "" then path else path ^ "?" ^ query
  in
  Helpers.redirect ~status request location

let trailing_slash
    ?status
    (policy : [< `Strict | `Drop | `Append | `Redirect_drop | `Redirect_append])
    next_handler
    request =
  let path = Router.path request in
  if Message.target request = "*" || path = [] || path = [""] then
    (* The asterisk-form target is not a path. Check the target rather than
       [path = ["*"]], since [/%2A] also decodes to that path. The root path
       has no trailing slash to drop and must not be rewritten to the empty
       path. *)
    next_handler request
  else
    let trailing = has_trailing_slash path in
    match policy with
    | `Strict -> next_handler request
    | `Drop when trailing ->
      Router.set_path request (Formats.drop_trailing_slash path);
      next_handler request
    | `Append when not trailing ->
      Router.set_path request (path @ [""]);
      next_handler request
    | `Redirect_drop when trailing ->
      redirect_to_canonical ?status request (Formats.drop_trailing_slash path)
    | `Redirect_append when not trailing ->
      redirect_to_canonical ?status request (path @ [""])
    | `Drop | `Append | `Redirect_drop | `Redirect_append ->
      (* Already in the canonical form for this policy. *)
      next_handler request

(* RFC 3986 section 5.2.4 on decoded segments, so that "%2e%2e" counts as "..",
   as the WHATWG URL Standard has it: "." is dropped, ".." drops the segment
   before it, and neither goes above the root. A final "." or ".." leaves a
   trailing slash: "/a/b/.." resolves to "/a/". *)
let remove_dot_segments path =
  let up = function
    | _ :: segments -> segments
    | [] -> []
  in
  let rec remove reversed = function
    | [] -> List.rev reversed
    | ["."] -> List.rev ("" :: reversed)
    | [".."] -> List.rev ("" :: up reversed)
    | "." :: path -> remove reversed path
    | ".." :: path -> remove (up reversed) path
    | segment :: path -> remove (segment :: reversed) path
  in
  remove [] path

(* [Router.path] comes from [Formats.from_path], which drops empty segments, so
   look for them in the raw target. The empty strings that the leading and a
   trailing slash leave around the segments are not empty segments. *)
let has_empty_segment request =
  let path, _query = Formats.split_target (Message.target request) in
  let rec inner = function
    | [] | [_] -> false
    | "" :: _ -> true
    | _ :: segments -> inner segments
  in
  match String.split_on_char '/' path with
  | "" :: segments -> inner segments
  | segments -> inner segments

(* The parameter of [normalize_path] below shadows the name. *)
let apply_trailing_slash = trailing_slash

let normalize_path
    ?status
    ?(trailing_slash :
        [`Strict | `Drop | `Append | `Redirect_drop | `Redirect_append] =
      `Strict)
    next_handler
    request =
  if Message.target request = "*" then
    next_handler request
  else
    let path = Router.path request in
    let normalized = remove_dot_segments path in
    if normalized = path && not (has_empty_segment request) then
      apply_trailing_slash ?status trailing_slash next_handler request
    else
      (* Apply a redirecting trailing-slash policy in the same redirect. The
         root keeps its slash. *)
      let normalized =
        match trailing_slash with
        | `Redirect_drop when normalized <> [""] ->
          Formats.drop_trailing_slash normalized
        | `Redirect_append when not (has_trailing_slash normalized) ->
          normalized @ [""]
        | `Strict | `Drop | `Append | `Redirect_drop | `Redirect_append ->
          normalized
      in
      redirect_to_canonical ?status request normalized
