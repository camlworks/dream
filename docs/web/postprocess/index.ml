(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

open Soup

let stdlib_base = "https://ocaml.org/manual/latest/api/"

(* Dream's public types [message], [client], and [server] are aliases for
   types from the internal [Dream_pure] library. Odoc links to the internal
   library, which is not part of the published documentation site, so display
   these types as abstract, as intended. *)
let hide_internal_aliases soup =
  soup
  $$ ".spec.type > code"
  |> Soup.iter (fun code ->
      if Soup.select "a[href*=dream-pure]" code |> Soup.count > 0 then begin
        let full_text = Soup.texts code |> String.concat "" in
        match String.index_opt full_text '=' with
        | None -> ()
        | Some equals ->
          let length = ref equals in
          while
            !length > 0
            && (full_text.[!length - 1] = ' ' || full_text.[!length - 1] = '\t')
          do
            decr length
          done;
          let remaining = ref !length in
          let rec visit node =
            if !remaining <= 0 then
              Soup.delete node
            else
              match
                Soup.element node
              with
              | Some element ->
                Soup.children element |> Soup.to_list |> List.iter visit
              | None -> (
                if Soup.is_text node then
                  match
                    Soup.leaf_text node
                  with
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
                  | None -> ())
          in
          Soup.children code |> Soup.to_list |> List.iter visit
      end)

let has_prefix prefix text =
  let prefix_length = String.length prefix in
  String.length text >= prefix_length
  && String.sub text 0 prefix_length = prefix

let has_suffix suffix text =
  let suffix_length = String.length suffix in
  let text_length = String.length text in
  text_length >= suffix_length
  && String.sub text (text_length - suffix_length) suffix_length = suffix

let find_substring needle text =
  let needle_length = String.length needle in
  let text_length = String.length text in
  let rec loop index =
    if index + needle_length > text_length then
      None
    else if String.sub text index needle_length = needle then
      Some index
    else
      loop (index + 1)
  in
  loop 0

let strip_index_html path =
  if path = "index.html" then
    ""
  else if has_suffix "/index.html" path then
    String.sub path 0 (String.length path - String.length "/index.html")
  else
    path

(* Dune's @doc-new target resolves references to dependencies and the standard
   library by generating their documentation as siblings of Dream's. The site
   is a single page, so point those links at the corresponding ocaml.org docs
   instead of relying on the generated sibling directories. *)
let rewrite_doc_link href =
  if
    href = ""
    || href.[0] = '#'
    || has_prefix "http" href
    || has_prefix "mailto:" href
  then
    href
  else
    match
      find_substring "stdlib/" href
    with
    | Some index ->
      let suffix = String.length "stdlib/" in
      let rest =
        String.sub href (index + suffix) (String.length href - index - suffix)
      in
      let path, _fragment =
        match String.index_opt rest '#' with
        | Some hash ->
          ( String.sub rest 0 hash,
            String.sub rest hash (String.length rest - hash) )
        | None -> (rest, "")
      in
      let path =
        if has_prefix "Stdlib/" path then
          String.sub path (String.length "Stdlib/")
            (String.length path - String.length "Stdlib/")
        else
          path
      in
      let path = strip_index_html path in
      let module_name =
        if path = "" then
          "Stdlib"
        else
          String.concat "." (String.split_on_char '/' path)
      in
      stdlib_base ^ module_name ^ ".html"
    | None ->
      begin match find_substring "findlib-" href with
      | Some index ->
        let suffix = String.length "findlib-" in
        let rest =
          String.sub href (index + suffix) (String.length href - index - suffix)
        in
        begin match String.index_opt rest '/' with
        | None -> href
        | Some slash ->
          let rest =
            String.sub rest (slash + 1) (String.length rest - slash - 1)
          in
          begin match String.index_opt rest '/' with
          | None -> href
          | Some slash ->
            let package = String.sub rest 0 slash in
            let doc_path =
              String.sub rest (slash + 1) (String.length rest - slash - 1)
            in
            Printf.sprintf "https://ocaml.org/p/%s/latest/doc/%s/%s" package
              package doc_path
          end
        end
      | None ->
        let rec strip_relative path =
          if has_prefix "../" path then
            strip_relative (String.sub path 3 (String.length path - 3))
          else
            path
        in
        let rest = strip_relative href in
        begin match String.index_opt rest '/' with
        | None -> href
        | Some slash ->
          let package = String.sub rest 0 slash in
          if package = "odoc.support" then
            href
          else
            let doc_path =
              String.sub rest (slash + 1) (String.length rest - slash - 1)
            in
            Printf.sprintf "https://ocaml.org/p/%s/latest/doc/%s/%s" package
              package doc_path
        end
      end

let rewrite_doc_links soup =
  soup
  $$ "a[href]"
  |> Soup.iter (fun link ->
      match Soup.attribute "href" link with
      | Some href ->
        let rewritten = rewrite_doc_link href in
        if rewritten <> href then
          Soup.set_attribute "href" rewritten link
      | None -> ())

let add_multiline_classes soup =
  soup
  $$ ".spec"
  |> Soup.iter (fun spec ->
      let text = Soup.texts spec |> String.concat "" in
      let has_variants_or_fields = Soup.select "ol" spec |> Soup.count > 0 in
      if has_variants_or_fields || String.contains text '\n' then
        Soup.add_class "multiline" spec)

let retarget_status soup =
  soup
  $$ "a[href=#type-status]"
  |> Soup.(iter (set_attribute "href" "#status_codes"))

let links_new_tabs soup =
  soup
  $$ "a[href^=http]"
  |> Soup.(
       iter (fun a ->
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

  Common.add_backing_lines soup;
  retarget_status content;
  rewrite_doc_links content;
  links_new_tabs content;

  Soup.(to_string content |> write_file destination)
