(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)



open Soup

let stdlib_base = "https://ocaml.org/manual/latest/api/"

(* Links for the standard library types that appear in signatures. Odoc renders
   these as plain identifiers because it does not load the standard library's
   documentation by default. This is deliberately type-based rather than
   signature-based, so changes to Dream's interface do not require updating
   this file. *)
let stdlib_links = [
  ("string", stdlib_base ^ "String.html");
  ("int", stdlib_base ^ "Int.html");
  ("bool", stdlib_base ^ "Bool.html");
  ("float", stdlib_base ^ "Float.html");
  ("unit", stdlib_base ^ "Unit.html");
  ("option", stdlib_base ^ "Option.html");
  ("list", stdlib_base ^ "List.html");
  ("char", stdlib_base ^ "Char.html");
  ("format4", stdlib_base ^ "Format.html");
  ("Format.formatter", stdlib_base ^ "Format.html");
  ("exn", "https://ocaml.org/manual/latest/coreexamples.html#s%3Aexceptions");
  ("Bigarray.int8_unsigned_elt",
    stdlib_base ^ "Bigarray.html#1_Elementkinds");
  ("Bigarray.c_layout", stdlib_base ^ "Bigarray.html#1_Arraylayouts");
  ("Bigarray.Array1.t", stdlib_base ^ "Bigarray.Array1.html");
  ("Lwt.t", "https://ocsigen.org/lwt/latest/api/Lwt#2_Fundamentals");
]

let is_identifier_char = function
  | 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' | '\'' | '.' -> true
  | _ -> false

let link_text text =
  let length = String.length text in
  let found = ref false in
  let add_text acc start stop =
    if stop > start then
      Soup.create_text (String.sub text start (stop - start)) :: acc
    else
      acc
  in
  let rec loop index literal_start acc =
    if index >= length then
      List.rev (add_text acc literal_start length)
    else if is_identifier_char text.[index] then begin
      let stop = ref (index + 1) in
      while !stop < length && is_identifier_char text.[!stop] do
        incr stop
      done;
      let token = String.sub text index (!stop - index) in
      match List.assoc_opt token stdlib_links with
      | Some href ->
        found := true;
        let acc = add_text acc literal_start index in
        let link =
          Soup.create_element
            ~attributes:[("href", href)]
            ~inner_text:token
            "a"
          |> Soup.coerce
        in
        loop !stop !stop (link :: acc)
      | None ->
        loop !stop literal_start acc
    end else
      loop (index + 1) literal_start acc
  in
  let nodes = loop 0 0 [] in
  if !found then Some nodes else None

let link_types soup =
  let rec visit node =
    match Soup.element node with
    | Some element ->
      if Soup.name element = "a" then ()
      else
        Soup.children element |> Soup.iter visit
    | None ->
      if Soup.is_text node then
        match Soup.leaf_text node with
        | Some text ->
          begin match link_text text with
          | Some replacements ->
            List.iter (Soup.insert_before node) replacements;
            Soup.delete node
          | None -> ()
          end
        | None -> ()
  in
  soup $$ ".spec code" |> Soup.iter (fun code ->
    Soup.children code |> Soup.iter visit)

let replace_unresolved soup =
  soup $$ ".xref-unresolved" |> Soup.iter (fun element ->
    match Soup.leaf_text element with
    | Some "Stdlib" ->
      begin match Soup.next_sibling element with
      | Some next when Soup.is_text next ->
        begin match Soup.leaf_text next with
        | Some text when String.length text > 0 && text.[0] = '.' ->
          let rest = String.sub text 1 (String.length text - 1) in
          Soup.replace next (Soup.create_text rest)
        | _ -> ()
        end
      | _ -> ()
      end;
      Soup.delete element
    | Some "Lwt" ->
      begin match Soup.next_sibling element with
      | Some next when Soup.is_text next ->
        begin match Soup.leaf_text next with
        | Some text
            when String.length text >= 2 && String.sub text 0 2 = ".t" ->
          let link =
            Soup.create_element
              ~attributes:[
                ("href",
                  "https://ocsigen.org/lwt/latest/api/Lwt#2_Fundamentals")]
              ~inner_text:"Lwt.t"
              "a"
          in
          Soup.insert_before element link;
          Soup.delete element;
          let rest = String.sub text 2 (String.length text - 2) in
          if rest = "" then
            Soup.delete next
          else
            Soup.replace next (Soup.create_text rest)
        | _ -> ()
        end
      | _ -> ()
      end
    | _ -> ())

(* Dream's public types [message], [client], and [server] are aliases for
   types from the internal [Dream_pure] library. Odoc links to the internal
   library, which is not part of the published documentation site, so display
   these types as abstract, as intended. *)
let hide_internal_aliases soup =
  soup $$ ".spec.type > code" |> Soup.iter (fun code ->
    if Soup.select "a[href*=dream-pure]" code |> Soup.count > 0 then begin
      let full_text = Soup.texts code |> String.concat "" in
      match String.index_opt full_text '=' with
      | None -> ()
      | Some equals ->
        let length = ref equals in
        while !length > 0 &&
            (full_text.[!length - 1] = ' ' ||
              full_text.[!length - 1] = '\t') do
          decr length
        done;
        let remaining = ref !length in
        let rec visit node =
          if !remaining <= 0 then
            Soup.delete node
          else match Soup.element node with
          | Some element ->
            Soup.children element
            |> Soup.to_list
            |> List.iter visit
          | None ->
            if Soup.is_text node then
              match Soup.leaf_text node with
              | Some text ->
                let text_length = String.length text in
                if text_length <= !remaining then
                  remaining := !remaining - text_length
                else begin
                  let kept = String.sub text 0 !remaining in
                  remaining := 0;
                  Soup.insert_before node (Soup.create_text kept);
                  Soup.delete node
                end
              | None -> ()
        in
        Soup.children code
        |> Soup.to_list
        |> List.iter visit
    end)

let add_multiline_classes soup =
  soup $$ ".spec" |> Soup.iter (fun spec ->
    let text = Soup.texts spec |> String.concat "" in
    let has_variants_or_fields =
      Soup.select "ol" spec |> Soup.count > 0
    in
    if has_variants_or_fields || String.contains text '\n' then
      Soup.add_class "multiline" spec)

let retarget_status soup =
  soup $$ "a[href=#type-status]"
  |> Soup.(iter (set_attribute "href" "#status_codes"))

let links_new_tabs soup =
  soup $$ "a[href^=http]"
  |> Soup.(iter (fun a ->
    set_attribute "target" "_blank" a;
    set_attribute "rel" "noreferrer noopener" a))

let () =
  let source = Sys.argv.(1) in
  let destination = Sys.argv.(2) in
  let soup = Soup.(read_file source |> parse) in
  let content = soup $ "div.odoc-content" in

  soup $$ "nav.odoc-toc li > ul" |> Soup.iter delete;

  soup $ "nav.odoc-toc" |> Soup.prepend_child content;

  add_multiline_classes soup;
  hide_internal_aliases soup;
  replace_unresolved soup;
  link_types soup;

  Common.add_backing_lines soup;
  retarget_status content;
  links_new_tabs content;

  Soup.(to_string content |> write_file destination)
