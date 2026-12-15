(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

let parse string =
  string
  |> Dream.from_cookie
  |> List.map (fun (name, value) -> Printf.sprintf "%S=%S" name value)
  |> String.concat "; "
  |> Printf.printf "[%s]\n"

let%expect_test _ =
  parse "";
  parse "a";
  parse " a ";
  parse "a=b";
  parse " a = b ";
  parse "a=\"b\"";
  (* TODO This appears to parse incorrectly w.r.t RFC. *)
  parse "a=b;c=d";
  parse "a=b; c=d";
  parse "a=b ; c=d";
  parse "a=b;c";
  parse "a;c=d";
  [%expect
    {|
    []
    []
    []
    ["a"="b"]
    ["a"="b"]
    ["a"="\"b\""]
    ["a"="b"; "c"="d"]
    ["a"="b"; "c"="d"]
    ["a"="b"; "c"="d"]
    ["a"="b"]
    ["c"="d"] |}]

let show = Printf.printf "%S\n"

(* Servers must not produce nameless cookies (RFC 10025 §4.1.1): browsers may
   serialize them unpredictably (§5.8.3 step 6). See #489 and #476. *)

let show_or_exn f =
  match f () with
  | header -> show header
  | exception Invalid_argument message ->
    Printf.printf "Invalid_argument %S\n" message

let show_invalid f =
  match f () with
  | _ -> print_endline "accepted"
  | exception Invalid_argument _ -> print_endline "Invalid_argument"

let%expect_test "cookie name and value validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "" "");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "");
  show_or_exn (fun () -> Dream.to_set_cookie "" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "" "b" ~secure:true);
  show_or_exn (fun () -> Dream.to_set_cookie "=" "=");
  show_or_exn (fun () -> Dream.to_set_cookie ";" ";");
  show_or_exn (fun () -> Dream.to_set_cookie "a=b" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "a b" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "a\r\n" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "a\x80" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b;");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b c");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b,");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b\\c");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b\r\nX: y");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "\"b\"");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "\"b");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b=");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "\x80");
  [%expect
    {|
    "a=b"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    "a="
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: empty cookie name"
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"=\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \";\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a=b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a\\r\\n\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie name \"a\\128\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"b;\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"b c\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"b,\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"b\\\\c\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"b\\r\\nX: y\""
    "a=\"b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"\\\"b\""
    "a=b="
    Invalid_argument "Dream.to_set_cookie: invalid cookie value \"\\128\""
    |}]

let day = 60. *. 60. *. 24.
let month = day *. 30.

let%expect_test "valid expiration dates" =
  show @@ Dream.to_set_cookie "a" "b" ~expires:1616431310.;
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. -. day);
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. day);
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (2. *. day));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (3. *. day));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (4. *. day));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (5. *. day));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (6. *. day));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. -. month);
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. -. (2. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. month);
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (2. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (3. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (4. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (5. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (6. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (7. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (8. *. month));
  show @@ Dream.to_set_cookie "a" "b" ~expires:(1616431310. +. (9. *. month));
  [%expect
    {|
    "a=b; Expires=Mon, 22 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Sun, 21 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Tue, 23 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Wed, 24 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Thu, 25 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Fri, 26 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Sat, 27 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Sun, 28 Mar 2021 16:41:50 GMT"
    "a=b; Expires=Sat, 20 Feb 2021 16:41:50 GMT"
    "a=b; Expires=Thu, 21 Jan 2021 16:41:50 GMT"
    "a=b; Expires=Wed, 21 Apr 2021 16:41:50 GMT"
    "a=b; Expires=Fri, 21 May 2021 16:41:50 GMT"
    "a=b; Expires=Sun, 20 Jun 2021 16:41:50 GMT"
    "a=b; Expires=Tue, 20 Jul 2021 16:41:50 GMT"
    "a=b; Expires=Thu, 19 Aug 2021 16:41:50 GMT"
    "a=b; Expires=Sat, 18 Sep 2021 16:41:50 GMT"
    "a=b; Expires=Mon, 18 Oct 2021 16:41:50 GMT"
    "a=b; Expires=Wed, 17 Nov 2021 16:41:50 GMT"
    "a=b; Expires=Fri, 17 Dec 2021 16:41:50 GMT"
    |}]

let%expect_test "expiration bounds" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:nan);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:(-11676096000.));
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:(-11644473600.));
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:253402300800.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:253370764800.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:infinity);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~expires:neg_infinity);
  [%expect
    {|
    Invalid_argument "Dream.to_set_cookie: invalid expiration date"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Mon, 01 Jan 1601 00:00:00 GMT"
    "a=b; Expires=Fri, 31 Dec 9999 23:59:59 GMT"
    "a=b; Expires=Fri, 01 Jan 9999 00:00:00 GMT"
    Invalid_argument "Dream.to_set_cookie: invalid expiration date"
    Invalid_argument "Dream.to_set_cookie: invalid expiration date"
    |}]

let%expect_test "Max-Age validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:42.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:(-1.));
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:0.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1.4);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1.6);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:(-1.4));
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:0.4);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:(-0.));
  show_or_exn (fun () ->
      Dream.to_set_cookie "a" "b" ~max_age:0. ~expires:1616431310.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:nan);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:infinity);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:neg_infinity);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:34560001.);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~max_age:1e21);
  [%expect
    {|
    "a=b; Max-Age=1"
    "a=b; Max-Age=42"
    "a=b; Max-Age=-1"
    "a=b; Max-Age=0"
    "a=b; Max-Age=1"
    "a=b; Max-Age=1"
    "a=b; Max-Age=-2"
    "a=b; Max-Age=0"
    "a=b; Max-Age=0"
    "a=b; Expires=Mon, 22 Mar 2021 16:41:50 GMT; Max-Age=0"
    Invalid_argument "Dream.to_set_cookie: invalid Max-Age nan"
    Invalid_argument "Dream.to_set_cookie: invalid Max-Age inf"
    Invalid_argument "Dream.to_set_cookie: invalid Max-Age -inf"
    "a=b; Max-Age=34560001"
    "a=b; Max-Age=1000000000000000000000"
    |}]

let%expect_test "Domain validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"abc");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"sub.example.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"3com.example");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:".example.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"example.com.");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"a..b");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"-a.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"a-.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"a_b.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"a b.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"\xc3\xa9.com");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~domain:"..example.com");
  [%expect
    {|
    "a=b; Domain=abc"
    "a=b; Domain=sub.example.com"
    "a=b; Domain=3com.example"
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"\""
    "a=b; Domain=example.com"
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"example.com.\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"a..b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"-a.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"a-.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"a_b.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"a b.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \"\\195\\169.com\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie domain \".example.com\""
    |}]

let%expect_test "Path validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"abc");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/foo/bar");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/foo=bar");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/a;b");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/a\x00b");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/a\r\nb");
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~path:"/\xc3\xa9");
  [%expect
    {|
    "a=b; Path=abc"
    "a=b; Path="
    "a=b; Path=/foo/bar"
    "a=b; Path=/foo=bar"
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/a;b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/a\\000b\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/a\\r\\nb\""
    Invalid_argument "Dream.to_set_cookie: invalid cookie path \"/\\195\\169\""
    |}]

let%expect_test _ =
  show @@ Dream.to_set_cookie "a" "b" ~secure:true;
  show @@ Dream.to_set_cookie "a" "b" ~http_only:true;
  [%expect {|
    "a=b; Secure"
    "a=b; HttpOnly"
    |}]

let%expect_test "SameSite validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~same_site:`Strict);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~same_site:`Lax);
  show_or_exn (fun () -> Dream.to_set_cookie "a" "b" ~same_site:`None);
  show_or_exn (fun () ->
      Dream.to_set_cookie "a" "b" ~same_site:`None ~secure:true);
  [%expect
    {|
    "a=b; SameSite=Strict"
    "a=b; SameSite=Lax"
    Invalid_argument "Dream.to_set_cookie: SameSite=None requires the Secure attribute"
    "a=b; Secure; SameSite=None"
    |}]

let%expect_test "cookie prefix validation" =
  show_or_exn (fun () -> Dream.to_set_cookie "__Secure-a" "b" ~secure:true);
  show_or_exn (fun () -> Dream.to_set_cookie "__Secure-a" "b");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-a" "b" ~secure:true ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-a" "b" ~secure:true ~path:"/x");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-a" "b" ~secure:true ~path:"/"
        ~domain:"example.com");
  show_or_exn (fun () -> Dream.to_set_cookie "__Host-a" "b" ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Http-a" "b" ~secure:true ~http_only:true);
  show_or_exn (fun () -> Dream.to_set_cookie "__Http-a" "b" ~secure:true);
  show_or_exn (fun () -> Dream.to_set_cookie "__Http-a" "b" ~http_only:true);
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-Http-a" "b" ~secure:true ~http_only:true
        ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-Http-a" "b" ~secure:true ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-Http-a" "b" ~http_only:true ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-Http-a" "b" ~secure:true ~http_only:true
        ~path:"/x");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__Host-Http-a" "b" ~secure:true ~http_only:true
        ~path:"/" ~domain:"example.com");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__HOST-a" "b" ~secure:true ~path:"/");
  show_or_exn (fun () -> Dream.to_set_cookie "__HOST-a" "b");
  show_or_exn (fun () -> Dream.to_set_cookie "__secure-a" "b");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__HOST-HTTP-a" "b" ~secure:true ~http_only:true
        ~path:"/");
  show_or_exn (fun () ->
      Dream.to_set_cookie "__HOST-HTTP-a" "b" ~secure:true ~http_only:true
        ~path:"/x");
  [%expect
    {|
    "__Secure-a=b; Secure"
    Invalid_argument "Dream.to_set_cookie: __Secure- cookie requires the Secure attribute"
    "__Host-a=b; Path=/; Secure"
    Invalid_argument "Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, and no Domain"
    "__Http-a=b; Secure; HttpOnly"
    Invalid_argument "Dream.to_set_cookie: __Http- cookie requires the Secure and HttpOnly attributes"
    Invalid_argument "Dream.to_set_cookie: __Http- cookie requires the Secure and HttpOnly attributes"
    "__Host-Http-a=b; Path=/; Secure; HttpOnly"
    Invalid_argument "Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, Path=/, and no Domain"
    "__HOST-a=b; Path=/; Secure"
    Invalid_argument "Dream.to_set_cookie: __Host- cookie requires Secure, Path=/, and no Domain"
    Invalid_argument "Dream.to_set_cookie: __Secure- cookie requires the Secure attribute"
    "__HOST-HTTP-a=b; Path=/; Secure; HttpOnly"
    Invalid_argument "Dream.to_set_cookie: __Host-Http- cookie requires Secure, HttpOnly, Path=/, and no Domain"
    |}]

let%expect_test "cookie field size limits" =
  let label length = String.make length 'a' in
  show_invalid (fun () -> Dream.to_set_cookie (String.make 4095 'a') "b");
  show_invalid (fun () -> Dream.to_set_cookie (String.make 4096 'a') "b");
  show_invalid (fun () ->
      Dream.to_set_cookie "a" "b" ~path:(String.make 1024 '/'));
  show_invalid (fun () ->
      Dream.to_set_cookie "a" "b" ~path:(String.make 1025 '/'));
  show_invalid (fun () ->
      Dream.to_set_cookie "a" "b" ~domain:(label 64 ^ ".com"));
  show_invalid (fun () ->
      Dream.to_set_cookie "a" "b"
        ~domain:(String.concat "." [label 63; label 63; label 63; label 61]));
  show_invalid (fun () ->
      Dream.to_set_cookie "a" "b"
        ~domain:(String.concat "." [label 63; label 63; label 63; label 62]));
  [%expect
    {|
    accepted
    Invalid_argument
    accepted
    Invalid_argument
    Invalid_argument
    accepted
    Invalid_argument
    |}]

(* A cookie value may contain '='. *)

(* Origin: CPython Lib/test/test_http_cookies.py, test_basic (L26), at
   https://github.com/python/cpython/blob/59829477e0b03008c23e6901d655a1e9b0bb2c62/Lib/test/test_http_cookies.py#L26
   and jshttp/cookie src/parse-cookie.spec.ts, "should URL-decode values"
   (L41), at
   https://github.com/jshttp/cookie/blob/a437ef03993af559900010f62c294647589c29db/src/parse-cookie.spec.ts#L41 *)
let%expect_test _ =
  parse "keebler=E=mc2";
  parse "foo=\"bar=123456789&name=Magic+Mouse\"";
  [%expect
    {|
    ["keebler"="E=mc2"]
    ["foo"="\"bar=123456789&name=Magic+Mouse\""] |}]

(* Origin: not from an upstream suite; added for Dream. Both sources above
   split each pair at its first '=' only. *)
let%expect_test _ =
  parse "tok=YWJj==";
  parse "a=b=c; d=e";
  Dream.to_set_cookie "key" "xxx=" |> parse;
  [%expect
    {|
    ["tok"="YWJj=="]
    ["a"="b=c"; "d"="e"]
    ["key"="xxx="] |}]

(* Origin: not from an upstream suite; added for Dream. Dream ignores cookies
   without a name. Pieces such as "==__Host-eq=bad", "=__Host-eq=bad", and
   "=" are dropped. *)
let%expect_test _ =
  parse "==__Host-eq=bad";
  parse "=__Host-eq=bad";
  parse " =__Host-eq=bad";
  parse "=";
  parse "==__Host-eq=bad; __Host-eq=good";
  [%expect {|
    []
    []
    []
    []
    ["__Host-eq"="good"] |}]

(* Cookies are returned in header order, so Dream.cookie returns the first of
   duplicate names, as its documentation says. *)

(* What Dream.cookie returns for [name] when the request carries [header]. *)
let lookup header name =
  let request = Dream.request ~headers:[("Cookie", header)] "" in
  match Dream.cookie ~decrypt:false request name with
  | None -> print_endline "None"
  | Some value -> Printf.printf "Some %S\n" value

(* Origin: jshttp/cookie src/parse-cookie.spec.ts, "should ignore duplicate
   cookies" (L77-L90), at
   https://github.com/jshttp/cookie/blob/a437ef03993af559900010f62c294647589c29db/src/parse-cookie.spec.ts#L77 *)
let%expect_test _ =
  lookup "foo=%1;bar=bar;foo=boo" "foo";
  lookup "foo=false;bar=bar;foo=true" "foo";
  lookup "foo=;bar=bar;foo=boo" "foo";
  [%expect {|
    Some "%1"
    Some "false"
    Some "" |}]

(* Origin: Werkzeug tests/test_http.py, test_bad_cookies (L410), at
   https://github.com/pallets/werkzeug/blob/0f43c6ebd426039e4b99ec22535c2c8a2ec2f69f/tests/test_http.py#L410 *)
let%expect_test _ =
  parse "first=IamTheFirst ; a=1; oops ; a=2 ;second = andMeTwo;";
  parse "spam=ham; duck=mallard; ; ";
  [%expect
    {|
    ["first"="IamTheFirst"; "a"="1"; "a"="2"; "second"="andMeTwo"]
    ["spam"="ham"; "duck"="mallard"] |}]
(* Upstream (Werkzeug): "oops" is a cookie named "oops" with an empty value.
     No action: under RFC 10025 (§5.6, §5.8.3), a user agent sends a piece
     without '=' for a nameless cookie whose value is "oops". Dream drops it,
     as it drops every nameless cookie (see Dream.from_cookie). *)
