(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

module Formats = Dream_pure.Formats
module Message = Dream_pure.Message
module Status = Dream_pure.Status
module Stream = Dream_pure.Stream

(* Conditional-request handling for [Dream.static], shared by the Unix and
   MirageOS backends. It evaluates the request's preconditions against whatever
   validators ([ETag:], [Last-Modified:]) the loader put on its response. *)

(* The value of all [name] headers of [request], joined as a list (RFC 9110
   §5.3), or [None] if there is none. *)
let header request name =
  match Message.headers request name with
  | [] -> None
  | values -> Some (String.trim (String.concat "," values))

(* An entity-tag list (RFC 9110 §8.8.3): entity-tags, each an optional weakness
   prefix [W/] and a quoted opaque tag, separated by commas and optional
   whitespace. Opaque tags may contain commas, but only [etagc] characters.
   Returns the tags as (weak, opaque tag with its quotes), or [None] if the
   list is malformed. *)
let parse_entity_tags value =
  let length = String.length value in
  let is_ows c = c = ' ' || c = '\t' in
  let is_etagc c =
    c = '\x21' || (c >= '\x23' && c <= '\x7E') || Char.code c >= 0x80
  in
  let rec skip_ows index =
    if index < length && is_ows value.[index] then
      skip_ows (index + 1)
    else
      index
  in
  (* Parses one entity-tag at [index]. Returns whether it is weak, the quoted
     opaque tag, and the index just past its closing quote. *)
  let parse_tag index =
    let weak, index =
      if index + 1 < length && value.[index] = 'W' && value.[index + 1] = '/'
      then
        (true, index + 2)
      else
        (false, index)
    in
    if index >= length || value.[index] <> '"' then
      None
    else
      let rec scan i =
        if i >= length then
          None
        else if value.[i] = '"' then
          Some ((weak, String.sub value index (i + 1 - index)), i + 1)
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
      match
        parse_tag index
      with
      | None -> None
      | Some (tag, next) ->
        let after = skip_ows next in
        if after < length && value.[after] <> ',' then
          None
        else
          parse_list (tag :: tags) after
  in
  parse_list [] 0

(* A precondition header: absent, [*], a list of entity-tags, or malformed. A
   header with no entity-tags, such as an empty one, is present all the same:
   it lists no tag, so nothing matches it, and it still makes the date
   precondition ignored, since RFC 9110 §13.1.3 and §13.1.4 ignore the date
   whenever the request "contains" the entity-tag header. *)
let entity_tag_condition request name =
  match header request name with
  | None -> `Absent
  | Some "*" -> `Any
  | Some value -> (
    match parse_entity_tags value with
    | Some tags -> `Tags tags
    | None -> `Malformed)

let http_date request name =
  Option.bind (header request name) Formats.from_http_date

(* What evaluating the preconditions of a request for a [200 OK] response gives
   (RFC 9110 §13.2.2): the response itself, [304 Not Modified], or
   [412 Precondition Failed]. Only [Dream.static] calls this, so the method is
   GET or HEAD, and RFC 9110 §13.1.1 and §13.1.4 say an origin server MUST
   evaluate If-Match and If-Unmodified-Since for them.

   If-Match uses the strong comparison (§13.1.1, §8.8.3.2): it is true for [*]
   (step 1), true if a listed tag strongly matches the response's ETag (step 2),
   and false otherwise (step 3), which includes a weak or missing ETag and a
   value that is not a list of entity-tags. If-Unmodified-Since is ignored if
   the response has no Last-Modified or the date does not parse (§13.1.4). *)
let evaluate request response =
  let etag =
    match Message.header response "ETag" with
    | None -> None
    | Some value -> (
      match parse_entity_tags (String.trim value) with
      | Some [tag] -> Some tag
      | _ -> None)
  in
  let last_modified =
    Option.bind (Message.header response "Last-Modified") (fun value ->
        Formats.from_http_date (String.trim value))
  in
  let strong_match (weak, opaque) =
    match etag with
    | Some (false, etag) -> (not weak) && opaque = etag
    | _ -> false
  in
  let weak_match (_, opaque) =
    match etag with
    | Some (_, etag) -> opaque = etag
    | None -> false
  in
  let modified_since date =
    match last_modified with
    | Some last_modified -> last_modified > date
    | None -> true
  in
  (* Steps 1 and 2: If-Match, or else If-Unmodified-Since. *)
  let precondition_failed =
    match entity_tag_condition request "If-Match" with
    | `Any -> false
    | `Tags tags -> not (List.exists strong_match tags)
    | `Malformed -> true
    | `Absent -> (
      match (http_date request "If-Unmodified-Since", last_modified) with
      | Some date, Some _ -> modified_since date
      | _ -> false)
  in
  if precondition_failed then
    `Precondition_failed
  else (* Steps 3 and 4: If-None-Match, or else If-Modified-Since. *)
    let not_modified =
      match entity_tag_condition request "If-None-Match" with
      | `Any -> true
      | `Tags tags -> List.exists weak_match tags
      | `Malformed -> false
      | `Absent -> (
        match (http_date request "If-Modified-Since", last_modified) with
        | Some date, Some _ -> not (modified_since date)
        | _ -> false)
    in
    if not_modified then `Not_modified else `Proceed

(* Turn a fresh (validated) response into a [304 Not Modified]: no body, and only
   the headers a 304 is allowed to carry (RFC 9110 §15.4.5), plus
   [Last-Modified:], which that section permits for guiding cache updates. The
   original body is closed, since a custom loader may have given it a streamed
   body that would otherwise be left open. *)
let not_modified response =
  let allowed =
    [
      "cache-control";
      "content-location";
      "date";
      "etag";
      "expires";
      "last-modified";
      "vary";
    ]
  in
  let is_allowed (name, _) = List.mem (String.lowercase_ascii name) allowed in
  let headers = List.filter is_allowed (Message.all_headers response) in
  let%lwt () = Message.close (Message.client_stream response) in
  Message.response ~status:`Not_Modified ~headers Stream.empty Stream.null
  |> Lwt.return

let precondition_failed response =
  let%lwt () = Message.close (Message.client_stream response) in
  Message.response ~status:`Precondition_Failed Stream.empty Stream.null
  |> Lwt.return

let respond request response =
  if not (Status.is_successful (Message.status response)) then
    Lwt.return response
  else
    match
      evaluate request response
    with
    | `Proceed -> Lwt.return response
    | `Not_modified -> not_modified response
    | `Precondition_failed -> precondition_failed response
