(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)



module Formats = Dream_pure.Formats
module Message = Dream_pure.Message
module Stream = Dream_pure.Stream



(* Conditional-request handling for [Dream.static], shared by the Unix and
   MirageOS backends. It evaluates the request's preconditions against whatever
   validators ([ETag:], [Last-Modified:]) the loader put on its response. *)

(* Weak comparison of an [If-None-Match] entity-tag list against our tag, per
   RFC 9110 §8.8.3.2 / §13.1.2. [*] matches any current representation, and the
   weakness prefix [W/] is ignored when comparing. *)
let strip_weak tag =
  if String.length tag >= 2 && tag.[0] = 'W' && tag.[1] = '/' then
    String.sub tag 2 (String.length tag - 2)
  else
    tag

(* An entity-tag list (RFC 9110 §8.8.3): entity-tags, each an optional weakness
   prefix [W/] and a quoted opaque tag, separated by commas and optional
   whitespace. Opaque tags may contain commas, but only [etagc] characters.
   Returns the opaque tags with their quotes and without any weakness prefix
   or [None] if the list is malformed. *)
let parse_entity_tags value =
  let length = String.length value in
  let is_ows c = c = ' ' || c = '\t' in
  let is_etagc c =
    c = '\x21' || (c >= '\x23' && c <= '\x7E') || Char.code c >= 0x80
  in
  let rec skip_ows index =
    if index < length && is_ows value.[index] then skip_ows (index + 1)
    else index
  in
  (* Parses one entity-tag at [index]. Returns the quoted opaque tag and the
     index just past its closing quote. *)
  let parse_tag index =
    let index =
      if index + 1 < length && value.[index] = 'W' && value.[index + 1] = '/'
      then index + 2
      else index
    in
    if index >= length || value.[index] <> '"' then
      None
    else
      let rec scan i =
        if i >= length then
          None
        else if value.[i] = '"' then
          Some (String.sub value index (i + 1 - index), i + 1)
        else if is_etagc value.[i] then
          scan (i + 1)
        else
          None
      in
      scan (index + 1)
  in
  (* A comma is required between entity-tags. Empty elements (extra commas)
     are tolerated, as recipients must ignore a reasonable number of them
     (RFC 9110 §5.6.1). *)
  let rec parse_list tags index =
    let index = skip_ows index in
    if index >= length then
      Some (List.rev tags)
    else if value.[index] = ',' then
      parse_list tags (index + 1)
    else
      match parse_tag index with
      | None -> None
      | Some (tag, next) ->
        let after = skip_ows next in
        if after < length && value.[after] <> ',' then
          None
        else
          parse_list (tag::tags) after
  in
  parse_list [] 0

let if_none_match request etag =
  let etag = strip_weak (String.trim etag) in
  match Message.header request "If-None-Match" with
  | None -> false
  | Some value ->
    let value = String.trim value in
    value = "*" ||
    match parse_entity_tags value with
    | Some tags -> List.mem etag tags
    | None -> false

(* [If-Modified-Since] is only consulted when there is no [If-None-Match]
   (RFC 9110 §13.1.3). The representation is unmodified if [Last-Modified] is no
   later than the date in the header. Both may be in any of the three HTTP-date
   formats; if either does not parse, the header is ignored. *)
let if_modified_since request last_modified =
  match Message.header request "If-Modified-Since" with
  | None -> false
  | Some value ->
    match
      Formats.from_http_date (String.trim value),
      Formats.from_http_date (String.trim last_modified)
    with
    | Some date, Some last_modified -> last_modified <= date
    | _ -> false

(* Precedence follows the request, not the response: [If-Modified-Since] is
   consulted only when the request has no [If-None-Match] (RFC 9110 §13.1.3), so
   dispatch on which request header is present rather than on which validator the
   response happens to carry. *)
let is_fresh request response =
  if Message.has_header request "If-None-Match" then
    match Message.header response "ETag" with
    | Some etag -> if_none_match request etag
    | None -> false
  else
    match Message.header response "Last-Modified" with
    | Some last_modified -> if_modified_since request last_modified
    | None -> false

(* Turn a fresh (validated) response into a [304 Not Modified]: no body, and only
   the headers a 304 is allowed to carry (RFC 9110 §15.4.5), plus
   [Last-Modified:], which that section permits for guiding cache updates. The
   original body is closed, since a custom loader may have given it a streamed
   body that would otherwise be left open. *)
let not_modified response =
  let allowed = [
    "cache-control";
    "content-location";
    "date";
    "etag";
    "expires";
    "last-modified";
    "vary";
  ] in
  let is_allowed (name, _) = List.mem (String.lowercase_ascii name) allowed in
  let headers = List.filter is_allowed (Message.all_headers response) in
  let%lwt () = Message.close (Message.client_stream response) in
  Message.response ~status:`Not_Modified ~headers Stream.empty Stream.null
  |> Lwt.return

let respond request response =
  if Message.status response = `OK && is_fresh request response then
    not_modified response
  else
    Lwt.return response
