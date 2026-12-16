(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

module Formats = Dream_pure.Formats
module Message = Dream_pure.Message
module Method = Dream_pure.Method
module Status = Dream_pure.Status
module Stream = Dream_pure.Stream

let client_field =
  Message.new_field ~name:"dream.client" ~show_value:(fun client -> client) ()

(* TODO What should be reported when the client address is missing? This is a
   sign of local testing. *)
let client request =
  match Message.field request client_field with
  | None -> "127.0.0.1:0"
  | Some client -> client

let set_client request client = Message.set_field request client_field client

let tls_field =
  Message.new_field ~name:"dream.tls" ~show_value:string_of_bool ()

let tls request =
  match Message.field request tls_field with
  | Some true -> true
  | _ -> false

let set_tls request tls = Message.set_field request tls_field tls

let request ~client ~method_ ~target ~tls ~headers server_stream =
  let request =
    Message.request ~method_ ~target ~headers Stream.null server_stream
  in
  set_client request client;
  set_tls request tls;
  request

let request_with_body ?method_ ?target ?headers body =
  Message.request ?method_ ?target ?headers Stream.null (Stream.string body)

let response_with_body ?status ?code ?headers body =
  let response =
    Message.response ?status ?code ?headers Stream.null Stream.null
  in
  Message.set_body response body;
  response

let respond ?status ?code ?headers body =
  Lwt.return (response_with_body ?status ?code ?headers body)

let html ?status ?code ?headers body =
  let response = response_with_body ?status ?code ?headers body in
  Message.set_header response "Content-Type" Formats.text_html;
  Lwt.return response

let json ?status ?code ?headers body =
  let response = response_with_body ?status ?code ?headers body in
  Message.set_header response "Content-Type" Formats.application_json;
  Lwt.return response

(* The site prefix is applied to [Location] headers by [Site_prefix.with_site_prefix],
   so it doesn't need to be handled here.
   TODO request is still accepted for API compatibility. Remove? *)
let redirect ?status ?code ?headers _request location =
  let status = (status :> Status.redirection option) in
  let status =
    match (status, code) with
    | None, None -> Some `See_Other
    | _ -> status
  in
  let response = response_with_body ?status ?code ?headers "" in
  Message.set_header response "Location" (Formats.to_uri_reference location);
  Lwt.return response

(* Set by [head_response] on a response whose body it dropped. *)
let head_body_dropped : unit Message.field =
  Message.new_field ~name:"dream.head_body_dropped" ()

let stream ?status ?code ?headers ?(close = true) callback =
  let reader, writer = Stream.pipe () in
  let client_stream = Stream.stream reader Stream.no_writer
  and server_stream = Stream.stream Stream.no_reader writer in
  let response =
    Message.response ?status ?code ?headers client_stream server_stream
  in

  (* When the response answers a HEAD request, its body stream is closed, so the
     callback's next write raises [End_of_file]. That is expected, not an error
     worth logging. *)
  let ignore_dropped_head_body = function
    | End_of_file when Message.field response head_body_dropped <> None ->
      Lwt.return_unit
    | exn -> Lwt.fail exn
  in

  (* TODO Make sure the request id is propagated to the callback. *)
  Lwt.async (fun () ->
      Lwt.catch
        (fun () ->
          if close then
            match%lwt
              callback server_stream
            with
            | () -> Message.close server_stream
            | exception exn ->
              let%lwt () = Message.close server_stream in
              raise exn
          else
            callback server_stream)
        ignore_dropped_head_body);

  Lwt.return response

let empty ?headers status = respond ?headers ~status ""

(* Convert a response in place into the equivalent HEAD response: keep its
   status, headers, and per-message fields, but replace the body with an empty
   one, as required by RFC 9110 Section 9.3.2. Content-Length is preserved or
   derived from the body when it is already available; streamed bodies have no
   known length. The original client stream is closed so any streaming producer
   stops instead of writing to a stream that is no longer consumed. *)
let head_response response =
  Message.set_content_length_headers response;
  let old_client_stream = Message.client_stream response in
  Message.set_body response "";
  Message.set_field response head_body_dropped ();
  Message.close old_client_stream

let suppress_body_for_head request response =
  if Method.methods_equal (Message.method_ request) `HEAD then
    let%lwt () = head_response response in
    Lwt.return response
  else
    Lwt.return response

let not_found _ = respond ~status:`Not_Found ""

let websocket ?headers ?(close = true) callback =
  let response =
    Message.response ~status:`Switching_Protocols ?headers Stream.empty
      Stream.null
  in
  let websocket = Message.create_websocket response in

  (* TODO Make sure the request id is propagated to the callback. *)
  Lwt.async (fun () ->
      if close then
        match%lwt
          callback websocket
        with
        | () -> Message.close_websocket websocket
        | exception exn ->
          let%lwt () = Message.close_websocket websocket ~code:1005 in
          raise exn
      else
        callback websocket);

  Lwt.return response

let receive (_, server_stream) = Message.receive server_stream

let receive_fragment (_, server_stream) = Message.receive_fragment server_stream

let send ?text_or_binary ?end_of_message (_, server_stream) data =
  Message.send ?text_or_binary ?end_of_message server_stream data
