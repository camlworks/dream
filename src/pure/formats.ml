(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)



let html_escape s =
  let buffer = Buffer.create (String.length s * 2) in
  s |> String.iter begin function
    | '&' -> Buffer.add_string buffer "&amp;"
    | '<' -> Buffer.add_string buffer "&lt;"
    | '>' -> Buffer.add_string buffer "&gt;"
    | '"' -> Buffer.add_string buffer "&quot;"
    | '\'' -> Buffer.add_string buffer "&#x27;"
    | c -> Buffer.add_char buffer c
    end;
  Buffer.contents buffer



let to_base64url string =
  Base64.encode_string ~pad:false ~alphabet:Base64.uri_safe_alphabet string

let from_base64url string =
  match Base64.decode ~pad:false ~alphabet:Base64.uri_safe_alphabet string with
  | Error _ -> None
  | Ok result -> Some result



(* Each pair is split at its first '=', so a value may contain '='
   ("keebler=E=mc2"). A piece with no '=', or with an empty name, is not a
   named cookie and is dropped. The pairs are returned in their original
   order. *)
(* Open question (test/expect/pure/formats/cookie/imported.ml): values wrapped
   in DQUOTEs keep their quotes; Go, Werkzeug and CPython strip them, and RFC
   6265 allows the quoted form of cookie-value. Do clients send quoted values
   in practice? Dream's own encrypted cookies are unaffected either way. *)
let from_cookie s =
  s
  |> String.split_on_char ';'
  |> List.filter_map (fun pair ->
    match String.index_opt pair '=' with
    | None -> None
    | Some i ->
      let name = String.trim (String.sub pair 0 i) in
      let value = String.trim (String.sub pair (i + 1) (String.length pair - i - 1)) in
      if name = "" then
        None
      else
        Some (name, value))
(* Note: found ocaml-cookie and http-cookie libraries, but they appear to have
   equivalent code for parsing Cookie: headers, so there is no point in using
   them yet, especially as they have stringent OCaml version constraints for
   other parts of their code. *)
(* Note: this parser doesn't actually appear to comply with the RFC strictly. It
   accepts more characters than the spec allows. It doesn't treate DQUOTE
   specially. This might not be important, however, if user agents treat cookies
   as opaque, because then only Dream has to deal with its own cookies. *)

(* HTTP-date in IMF-fixdate form, e.g. [Sun, 06 Nov 1994 08:49:37 GMT]. This is
   the format of [Expires] in [Set-Cookie:] (RFC 10025 §4.1.1) and of HTTP
   header dates such as [Last-Modified:] (RFC 9110 §5.6.7). Returns [None] if
   [seconds] is not representable as a date. *)
let to_http_date seconds =
  match Ptime.of_float_s seconds with
  | None -> None
  | Some time ->
    let weekday =
      match Ptime.weekday time with
      | `Sun -> "Sun" | `Mon -> "Mon" | `Tue -> "Tue" | `Wed -> "Wed"
      | `Thu -> "Thu" | `Fri -> "Fri" | `Sat -> "Sat"
    in
    let ((y, m, d), ((hh, mm, ss), _tz_offset_s)) = Ptime.to_date_time time in
    let month =
      match m with
      | 1 -> "Jan" | 2 -> "Feb" | 3 -> "Mar" | 4 -> "Apr" | 5 -> "May"
      | 6 -> "Jun" | 7 -> "Jul" | 8 -> "Aug" | 9 -> "Sep" | 10 -> "Oct"
      | 11 -> "Nov" | 12 -> "Dec"
      | _ -> assert false
    in
    (* [Ptime.to_date_time] docs give range 0..60 for [ss], accounting for
       leap seconds. However, RFC 10025 §5.1.1 states:

       5.  Abort these steps and fail to parse the cookie-date if:

         *  the second-value is greater than 59.

         (Note that leap seconds cannot be represented in this syntax.)

       See https://www.rfc-editor.org/rfc/rfc10025#section-5.1.1.

       Even though [Ptime.to_date_time] time does not return leap seconds, in
       case I misunderstood the gmtime API, of system differences, or future
       refactoring, make sure no leap seconds creep into the output. *)
    let seconds =
      if ss < 60 then ss else 59 [@coverage off]
    in
    Some (Printf.sprintf "%s, %02i %s %04i %02i:%02i:%02i GMT"
      weekday d month y hh mm seconds)

(* The three HTTP-date formats (RFC 9110 section 5.6.7): IMF-fixdate
   ("Sun, 06 Nov 1994 08:49:37 GMT"), the obsolete RFC 850 format
   ("Sunday, 06-Nov-94 08:49:37 GMT") and asctime ("Sun Nov  6 08:49:37 1994").
   Returns the time in seconds since the epoch. Names are case-sensitive, as in
   the grammar, and the day name is not checked against the date. A two-digit
   RFC 850 year from 69 is read as 19xx, and below 69 as 20xx, as Go does. *)
let from_http_date string =
  let month = function
    | "Jan" -> Some 1 | "Feb" -> Some 2 | "Mar" -> Some 3 | "Apr" -> Some 4
    | "May" -> Some 5 | "Jun" -> Some 6 | "Jul" -> Some 7 | "Aug" -> Some 8
    | "Sep" -> Some 9 | "Oct" -> Some 10 | "Nov" -> Some 11 | "Dec" -> Some 12
    | _ -> None
  in
  let make year month_name day hours minutes seconds =
    match month month_name with
    | None -> None
    | Some month ->
      if hours > 23 || minutes > 59 || seconds > 60 then
        None
      else
        Ptime.of_date_time
          ((year, month, day), ((hours, minutes, seconds), 0))
        |> Option.map Ptime.to_float_s
  in
  let attempt format =
    try format () with Scanf.Scan_failure _ | Failure _ | End_of_file -> None
  in
  let imf_fixdate () =
    Scanf.sscanf string "%3s, %2u %3s %4u %2u:%2u:%2u GMT%!"
      (fun _ day month year hours minutes seconds ->
        make year month day hours minutes seconds)
  in
  let rfc850 () =
    Scanf.sscanf string "%[A-Za-z], %2u-%3s-%2u %2u:%2u:%2u GMT%!"
      (fun _ day month year hours minutes seconds ->
        let year = if year >= 69 then 1900 + year else 2000 + year in
        make year month day hours minutes seconds)
  in
  let asctime () =
    Scanf.sscanf string "%3s %3s %2u %2u:%2u:%2u %4u%!"
      (fun _ month day hours minutes seconds year ->
        make year month day hours minutes seconds)
  in
  match attempt imf_fixdate with
  | Some _ as time -> time
  | None ->
    match attempt rfc850 with
    | Some _ as time -> time
    | None -> attempt asctime



let starts_with ~prefix string =
  let prefix_length = String.length prefix in
  String.length string >= prefix_length
  && String.sub string 0 prefix_length = prefix

let for_all predicate string =
  let length = String.length string in
  let rec loop index =
    index = length || (predicate string.[index] && loop (index + 1))
  in
  loop 0

(* RFC 9110 §5.6.2 token. *)
let is_token_character = function
  | '!' | '#' | '$' | '%' | '&' | '\'' | '*' | '+' | '-' | '.' | '^' | '_'
  | '`' | '|' | '~'
  | '0' .. '9' | 'A' .. 'Z' | 'a' .. 'z' ->
    true
  | _ -> false

(* RFC 9110 §5.5 field-value. This allows SP, HTAB, visible ASCII and
   obs-text, but rejects CR, LF, NUL and the other control characters. *)
let is_header_value_character = function
  | '\t' | '\x20' .. '\x7E' | '\x80' .. '\xFF' -> true
  | _ -> false

(* RFC 9110 §5.5 does not allow a field value to begin or end with
   whitespace. *)
let is_ows = function
  | ' ' | '\t' -> true
  | _ -> false

let validate_header_name name =
  if name = "" then
    invalid_arg "Dream: empty header name";
  if not (for_all is_token_character name) then
    invalid_arg (Printf.sprintf "Dream: invalid header name %S" name)

let validate_header_value value =
  let length = String.length value in
  if not (for_all is_header_value_character value)
    || (length > 0 && (is_ows value.[0] || is_ows value.[length - 1]))
  then
    invalid_arg (Printf.sprintf "Dream: invalid header value %S" value)

let validate_header name value =
  validate_header_name name;
  validate_header_value value

let headers_are_valid headers =
  try
    List.iter (fun (name, value) -> validate_header name value) headers;
    true
  with Invalid_argument _ -> false

(* HTTP/2 pseudo-headers have a leading colon, e.g. [:method]. They are not
   regular header fields, but Dream still exposes the HTTP/2 header list, so
   accept the pseudo-headers defined for requests. HTTP/2 requires their names
   to be lowercase. *)
let request_pseudo_header_names =
  [":method"; ":scheme"; ":authority"; ":path"; ":protocol"]

let validate_request_header_name name =
  if String.length name > 0 && name.[0] = ':' then begin
    if not (List.mem name request_pseudo_header_names) then
      invalid_arg (Printf.sprintf "Dream: invalid header name %S" name)
  end
  else
    validate_header_name name

let validate_request_header name value =
  validate_request_header_name name;
  validate_header_value value

let request_headers_are_valid headers =
  try
    List.iter
      (fun (name, value) -> validate_request_header name value)
      headers;
    true
  with Invalid_argument _ -> false

(* RFC 10025 §4.1.1 cookie-octet. *)
let is_cookie_octet = function
  | '\x21' | '\x23' .. '\x2B' | '\x2D' .. '\x3A' | '\x3C' .. '\x5B'
  | '\x5D' .. '\x7E' ->
    true
  | _ -> false

let validate_name name =
  if name = "" then
    invalid_arg "Dream.to_set_cookie: empty cookie name";
  if not (for_all is_token_character name) then
    invalid_arg (Printf.sprintf
      "Dream.to_set_cookie: invalid cookie name %S" name)

let validate_value value =
  let length = String.length value in
  let is_quoted = length >= 2 && value.[0] = '"' && value.[length - 1] = '"' in
  let content =
    if is_quoted then String.sub value 1 (length - 2) else value
  in
  if not (for_all is_cookie_octet content) then
    invalid_arg (Printf.sprintf
      "Dream.to_set_cookie: invalid cookie value %S" value)

(* User agents ignore a leading dot in the Domain attribute (RFC 10025
   §5.6.3), and some applications still send one. Accept it for compatibility
   and normalize it away, so that the emitted header stays within the
   server-side grammar. *)
let normalize_domain domain =
  if String.length domain > 0 && domain.[0] = '.' then
    String.sub domain 1 (String.length domain - 1)
  else
    domain

(* RFC 10025 §4.1.1: domain-value is a <subdomain> as defined in RFC 1034
   §3.5 and enhanced by RFC 1123 §2.1. RFC 1034 limits a domain name to 255
   octets in wire format, including label-length octets and the root; in the
   textual form used by the Domain attribute, the limit is 253 octets. *)
let validate_domain domain =
  let valid_label label =
    let length = String.length label in
    length > 0 && length <= 63
    && label.[0] <> '-' && label.[length - 1] <> '-'
    && for_all (function
      | '0' .. '9' | 'A' .. 'Z' | 'a' .. 'z' | '-' -> true
      | _ -> false) label
  in
  let length = String.length domain in
  if length = 0 || length > 253
    || domain.[0] = '.' || domain.[length - 1] = '.'
    || not (List.for_all valid_label (String.split_on_char '.' domain))
  then
    invalid_arg (Printf.sprintf
      "Dream.to_set_cookie: invalid cookie domain %S" domain)

(* RFC 10025 §4.1.1 av-octet. *)
let is_av_octet = function
  | '\x20' .. '\x3A' | '\x3C' .. '\x7E' -> true
  | _ -> false

let validate_path path =
  if String.length path > 1024 || not (for_all is_av_octet path) then
    invalid_arg (Printf.sprintf
      "Dream.to_set_cookie: invalid cookie path %S" path)

let validate_prefix name ~secure ~http_only ~domain ~path =
  (* User agents match cookie name prefixes case-insensitively (RFC 10025
     §5.4), so validate them the same way here. *)
  let name = String.lowercase_ascii name in
  if starts_with ~prefix:"__host-http-" name
    && not (secure && http_only && domain = None && path = Some "/")
  then
    invalid_arg
      ("Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, "
       ^ "Path=/, and no Domain");
  if starts_with ~prefix:"__http-" name && not (secure && http_only) then
    invalid_arg
      ("Dream.to_set_cookie: __Http- cookie requires the Secure and HttpOnly "
       ^ "attributes");
  if starts_with ~prefix:"__host-" name
    && not (secure && domain = None && path = Some "/")
  then
    invalid_arg
      ("Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, "
       ^ "and no Domain");
  if starts_with ~prefix:"__secure-" name && not secure then
    invalid_arg
      "Dream.to_set_cookie: __Secure- cookie requires the Secure attribute"

(* 1601-01-01T00:00:00Z and 9999-12-31T23:59:59Z. *)
let first_cookie_date = -11644473600.
let last_cookie_date = 253402300799.

(* Servers must not produce nameless cookies (RFC 10025 §4.1.1): a browser
   sends one back as its bare value, which can then be read as another cookie
   (§5.8.3 step 6). *)
let to_set_cookie
    ?expires ?max_age ?domain ?path ?(secure = false) ?(http_only = false)
    ?same_site name value =

  let domain = Option.map normalize_domain domain in

  validate_name name;
  validate_value value;
  Option.iter validate_domain domain;
  Option.iter validate_path path;

  validate_prefix name ~secure ~http_only ~domain ~path;

  if String.length name + String.length value > 4096 then
    invalid_arg
      "Dream.to_set_cookie: cookie name and value exceed 4096 bytes";

  if same_site = Some `None && not secure then
    invalid_arg
      "Dream.to_set_cookie: SameSite=None requires the Secure attribute";

  let expires =
    match expires with
    | None -> ""
    | Some seconds ->
      let invalid () =
        invalid_arg "Dream.to_set_cookie: invalid expiration date"
      in
      match classify_float seconds with
      | FP_nan | FP_infinite -> invalid ()
      | FP_normal | FP_subnormal | FP_zero ->
        let seconds =
          if seconds < first_cookie_date then first_cookie_date
          else if seconds > last_cookie_date then last_cookie_date
          else seconds
        in
        match to_http_date seconds with
        | None -> invalid ()
        | Some date -> "; Expires=" ^ date
  in

  let max_age =
    match max_age with
    | None -> ""
    | Some seconds ->
      let invalid () =
        invalid_arg (Printf.sprintf
          "Dream.to_set_cookie: invalid Max-Age %g" seconds)
      in
      match classify_float seconds with
      | FP_nan | FP_infinite -> invalid ()
      | FP_normal | FP_subnormal | FP_zero ->
        let seconds = floor seconds in
        (* Avoid serializing negative zero as [Max-Age=-0]. *)
        let seconds =
          if seconds = 0. && Float.sign_bit seconds then 0. else seconds
        in
        Printf.sprintf "; Max-Age=%.0f" seconds
  in

  let domain =
    match domain with
    | None -> ""
    | Some domain -> Printf.sprintf "; Domain=%s" domain
  in

  let path =
    match path with
    | None -> ""
    | Some path -> Printf.sprintf "; Path=%s" path
  in

  let secure_av = if secure then "; Secure" else "" in

  let http_only_av = if http_only then "; HttpOnly" else "" in

  let same_site =
    match same_site with
    | None -> ""
    | Some `Strict -> "; SameSite=Strict"
    | Some `Lax -> "; SameSite=Lax"
    | Some `None -> "; SameSite=None"
  in

  Printf.sprintf "%s=%s%s%s%s%s%s%s%s"
    name value expires max_age domain path secure_av http_only_av same_site



let iri_safe_octets =
  String.init 128 (fun i -> Char.chr (i + 128))

let iri_generic =
  `Custom (`Generic, iri_safe_octets, "")

let to_percent_encoded ?(international = true) string =
  let component =
    if international then iri_generic
    else `Generic
  in
  Uri.pct_encode ~component string

(* [Location] is a URI-reference (RFC 9110 section 10.2.2), so it may only
   contain the characters of RFC 3986. Percent-encode the others: controls
   (which would also allow header injection), space, non-ASCII bytes, and the
   characters RFC 3986 excludes. Leave the URI syntax and existing percent
   escapes untouched, so that callers passing an already-encoded location get
   the same bytes back. *)
let to_uri_reference =
  let component = `Custom (`Path, ":/?#[]@%", "") in
  fun string ->
    Uri.pct_encode ~component string

let from_percent_encoded string =
  Uri.pct_decode string



let to_form_urlencoded dictionary =
  dictionary
  |> List.map (fun (name, value) -> name, [value])
  |> Uri.encoded_of_query

(* Decision needed (test/expect/pure/formats/form_urlencoded/imported.ml):
   "&" decodes to two ("", "") pairs, and "a=b&c=d&" gains a trailing one.
   WHATWG (web-platform-tests), CPython and Node all skip empty pieces. This
   reaches [Dream.form] and [Dream.all_queries]. [Uri.query_of_encoded] also
   splits values on ',', hence the rejoin below. Skipping empty pieces is the
   better behaviour, but changes the fields existing apps receive for such
   input. *)
let from_form_urlencoded string =
  if string = "" then
    []
  else
    (* [Uri.query_of_encoded] replaces '+' in place, which changes its argument
       on OCaml >= 5.5 when the string has no '&' and no '=' (mirage/ocaml-uri
       issue #185), so give it a copy. *)
    Bytes.to_string (Bytes.of_string string)
    |> Uri.query_of_encoded
    |> List.map (fun (name, values) -> name, String.concat "," values)



let split_origin_form string =
  (* [string] is an origin-form target (RFC 9112 §3.2.1): an absolute path,
     optionally followed by a query, and with no authority. Drop the fragment
     (everything from the first '#'), then split the path and query at the first
     '?'. The path is decoded per segment, reproducing [Uri.path] without running
     the whole target through [Uri.of_string], which misreads a leading "//" as
     introducing a host (issue #248) and so drops path components. Decoding per
     pre-split segment also preserves a standalone "%2F" segment, which
     [Uri.path] would otherwise collapse to a bare '/'. *)
  let string =
    match String.index_opt string '#' with
    | Some i -> String.sub string 0 i
    | None -> string
  in
  let path, query =
    match String.index_opt string '?' with
    | Some i ->
      String.sub string 0 i,
      String.sub string (i + 1) (String.length string - i - 1)
    | None -> string, ""
  in
  (* Decision needed (test/expect/server/router_imported.ml,
     test/expect/pure/formats/target/imported.ml): decoding turns "%2e%2e" into
     "..", and [from_path] below drops empty segments. So "/a/../c" binds a
     route parameter to "..", "/static/%2e%2e/etc/passwd" reaches a "**"
     handler as "/../etc/passwd", and "/x//z" matches "/x/z" with no redirect.
     [Dream.static] rejects such paths itself; other "**" handlers do not.
     Options: redirect to the cleaned path (Go), answer 400 (Plug, send,
     actix), or leave it to handlers and document it. Interacts with
     [Dream.trailing_slash]. *)
  let path =
    String.split_on_char '/' path
    |> List.map (fun segment ->
      Uri.pct_encode ~component:`Path (Uri.pct_decode segment))
    |> String.concat "/"
  in
  path, query

let is_digit = function
  | '0' .. '9' -> true
  | _ -> false

(* The authority-form, "host:port" (RFC 9112 section 3.2.3): no '/', '?' or
   '#', a non-empty host, and digits after the last ':', since an IPv6 literal
   in brackets contains colons of its own. *)
let is_authority_form string =
  not (String.contains string '/') &&
  not (String.contains string '?') &&
  not (String.contains string '#') &&
  match String.rindex_opt string ':' with
  | None | Some 0 -> false
  | Some i ->
    let port = String.sub string (i + 1) (String.length string - i - 1) in
    port <> "" && for_all is_digit port

let split_target string =
  (* Origin-form targets (the common case) begin with '/', and they are the only
     form affected by the leading-"//" bug (issue #248). Absolute-form and
     asterisk-form go to [Uri.of_string]. The authority-form is checked first,
     because Uri reads "host:port" as a scheme and a path. *)
  if String.length string > 0 && string.[0] = '/' then
    split_origin_form string
  else
    (* The authority-form (RFC 9112 section 3.2.3), used only with CONNECT, is
       "host:port" and has no path. [Uri.of_string] would read "host" as a
       scheme and "port" as the path. *)
    if is_authority_form string then
      "", ""
    else
      let uri = Uri.of_string string in
      let query =
        match Uri.verbatim_query uri with
        | Some query -> query
        | None -> ""
      in
      (* In an absolute-form target such as "http://h", an empty path is
         equivalent to "/" (RFC 9110 section 4.2.3). That section excepts the
         target of an OPTIONS request, which this function cannot see, so
         "OPTIONS http://h", a server-wide OPTIONS, also gets "/". *)
      let path =
        match Uri.path uri, Uri.host uri with
        | "", Some _ -> "/"
        | path, _ -> path
      in
      path, query

let from_path =
  (* Not tail-recursive. *)
  let rec filter_components = function
    | [] -> []
    | [""] as components -> components
    | ""::components -> filter_components components
    | component::components -> component::(filter_components components)
  in

  fun string ->
    let components =
      if string = "" then
        []
      else
        String.split_on_char '/' string
        |> filter_components
        |> List.map Uri.pct_decode
    in

    components

(* Not tail-recursive. Only called on the site prefix and route fragments during
   app setup. *)
let rec drop_trailing_slash = function
  | [] -> []
  | [""] -> []
  | component::components ->
    component::(drop_trailing_slash components)

let to_path ?(relative = false) ?(international = true) components =
  let rec filter_empty_components = function
    | ""::(_::_ as path) -> filter_empty_components path
    | component::path -> component::(filter_empty_components path)
    | [] -> []
  in
  let components = filter_empty_components components in

  let components =
    match relative, components with
    | false, [] -> [""; ""]
    | false, _ -> ""::components
    | true, _ -> components
  in

  components
  |> List.map (to_percent_encoded ~international)
  |> String.concat "/"



let text_html =
  "text/html; charset=utf-8"

let application_json =
  "application/json"
