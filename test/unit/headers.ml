(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)

let ( -: ) name f = Alcotest.test_case name `Quick f

let raises_invalid_argument f =
  match f () with
  | _ -> Alcotest.fail "expected Invalid_argument"
  | exception Invalid_argument _ -> ()

let tests =
  ( "headers",
    [
      "header"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.header request "C"
        |> Alcotest.(check (option string)) "header" (Some "d")
      end;
      "header none"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.header request "E"
        |> Alcotest.(check (option string)) "header" None
      end;
      "headers"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[("A", "b"); ("C", "d"); ("C", "e")] ""
        in
        Dream.headers request "C"
        |> Alcotest.(check (list string)) "headers" ["d"; "e"]
      end;
      "headers empty"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[("A", "b"); ("C", "d"); ("C", "e")] ""
        in
        Dream.headers request "F" |> Alcotest.(check (list string)) "headers" []
      end;
      "has_header"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.has_header request "C" |> Alcotest.(check bool) "has_header" true
      end;
      "has_header false"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.has_header request "E" |> Alcotest.(check bool) "has_header" false
      end;
      "all_headers"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[("A", "b"); ("C", "d"); ("C", "e")] ""
        in
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b"); ("C", "d"); ("C", "e")]
      end;
      "add_header"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b")] "" in
        Dream.add_header request "C" "d";
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b"); ("C", "d")]
      end;
      "add_header duplicate"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.add_header request "A" "e";
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b"); ("A", "e"); ("C", "d")]
      end;
      "add_header compares less"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b"); ("C", "d")] "" in
        Dream.add_header request "A" "a";
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b"); ("A", "a"); ("C", "d")]
      end;
      "drop_header"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[("A", "b"); ("C", "d"); ("C", "e")] ""
        in
        Dream.drop_header request "C";
        Dream.all_headers request
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b")]
      end;
      "drop_header absent"
      -: begin fun () ->
        let request = Dream.request ~headers:[("C", "d")] "" in
        Dream.drop_header request "A";
        Dream.all_headers request
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("C", "d")]
      end;
      "with_header"
      -: begin fun () ->
        let request = Dream.request ~headers:[("C", "d")] "" in
        Dream.set_header request "A" "b";
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "b"); ("C", "d")]
      end;
      "with_header present"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[("A", "b"); ("A", "c"); ("D", "e")] ""
        in
        Dream.set_header request "A" "f";
        Dream.all_headers request
        |> Dream.sort_headers
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "f"); ("D", "e")]
      end;
      "header validation: CRLF in request name"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A\r\nB", "c")] "")
      end;
      "header validation: CRLF in request value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A", "b\r\nc")] "")
      end;
      "header validation: LF in request value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A", "b\nc")] "")
      end;
      "header validation: NUL in request value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A", "b\000c")] "")
      end;
      "header validation: CRLF in response value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.response ~headers:[("A", "b\r\nc")] "")
      end;
      "header validation: add_header rejects CRLF"
      -: begin fun () ->
        let request = Dream.request "" in
        raises_invalid_argument (fun () ->
            Dream.add_header request "A" "b\r\nc");
        Dream.all_headers request
        |> Alcotest.(check (list (pair string string))) "all_headers" []
      end;
      "header validation: set_header leaves old header on failure"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "old")] "" in
        raises_invalid_argument (fun () ->
            Dream.set_header request "A" "new\r\n");
        Dream.all_headers request
        |> Alcotest.(check (list (pair string string)))
             "all_headers"
             [("A", "old")]
      end;
      "header validation: obs-text is allowed"
      -: begin fun () ->
        let request = Dream.request ~headers:[("A", "b\128c")] "" in
        Dream.header request "A"
        |> Alcotest.(check (option string)) "header" (Some "b\128c")
      end;
      "header validation: HTTP/2 pseudo-headers are accepted in requests"
      -: begin fun () ->
        let request =
          Dream.request ~headers:[(":method", "GET"); (":path", "/")] ""
        in
        Dream.header request ":path"
        |> Alcotest.(check (option string)) "header" (Some "/")
      end;
      "header validation: pseudo-headers are rejected in responses"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.response ~headers:[(":status", "200")] "")
      end;
      "header validation: unknown pseudo-header is rejected in requests"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[(":foo", "bar")] "")
      end;
      "header validation: response pseudo-header is rejected in requests"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[(":status", "200")] "")
      end;
      "header validation: pseudo-header names must be lowercase"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[(":Method", "GET")] "")
      end;
      "header validation: leading whitespace in value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A", " value")] "")
      end;
      "header validation: trailing whitespace in value"
      -: begin fun () ->
        raises_invalid_argument (fun () ->
            Dream.request ~headers:[("A", "value\t")] "")
      end;
    ] )
