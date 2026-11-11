(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Joseph Thomas *)

module Message = Dream_pure.Message

let log = Log.sub_log "dream.flash"

let five_minutes = 5. *. 60.

let storage_field = Message.new_field ~name:"dream.flash" ()

let flash_cookie = "dream.flash"

(* Encryption and base64 encoding increase the original size of the cookie
   text by ~4/3. The ciphertext also has a 29-byte overhead (version, nonce,
   and authentication tag), and the cookie name is counted toward the 4096-byte
   limit. With the "dream.flash" cookie name, a payload of about 3034 bytes is
   the largest that still fits, so use 3000 as a safe soft limit. *)
let content_byte_size_limit = 3000

let ( |>? ) = Option.bind

let flash request =
  let rec group x =
    match x with
    | x1 :: x2 :: rest -> (x1, x2) :: group rest
    | _ -> []
  in
  let unpack u =
    match u with
    | `String x -> x
    | _ -> failwith "Bad flash message content"
  in
  let x =
    Cookie.cookie request flash_cookie |>? fun value ->
    match Yojson.Basic.from_string value with
    | `List y -> Some (group @@ List.map unpack y)
    | _ -> None
  in
  Option.value x ~default:[]

let put_flash request category message =
  let outbox =
    match Message.field request storage_field with
    | Some outbox -> outbox
    | None ->
      let message = "Missing flash message middleware" in
      log.error (fun log -> log ~request "%s" message);
      failwith message
  in
  outbox := (category, message) :: !outbox

let flash_messages inner_handler request =
  log.debug (fun log ->
      let current =
        flash request
        |> List.map (fun (p, q) -> p ^ ": " ^ q)
        |> String.concat ", "
      in
      if String.length current > 0 then
        log ~request "Flash messages: %s" current
      else
        log ~request "%s" "No flash messages.");
  let outbox = ref [] in
  Message.set_field request storage_field outbox;
  let existing = Cookie.cookie request flash_cookie in
  let%lwt response = inner_handler request in
  let entries = List.rev !outbox in
  let () =
    match (existing, entries) with
    | None, [] -> ()
    | Some _, [] ->
      (* TODO Use drop_cookie? *)
      Cookie.set_cookie response request flash_cookie "" ~expires:0.
    | _, _ -> (
      let content =
        List.fold_right (fun (x, y) a -> `String x :: `String y :: a) entries []
      in
      let value = `List content |> Yojson.Basic.to_string in
      let () =
        if String.length value >= content_byte_size_limit then
          log.warning (fun log ->
              log ~request "Flash messages exceed soft size limit (%d bytes)"
                content_byte_size_limit)
        else
          ()
      in
      try
        Cookie.set_cookie response request flash_cookie value
          ~max_age:five_minutes
      with Invalid_argument message ->
        (* The cookie is too large to be represented. Do not fail the response
           just because flash messages could not be stored. *)
        log.error (fun log ->
            log ~request "Failed to set flash cookie: %s" message))
  in
  Lwt.return response
