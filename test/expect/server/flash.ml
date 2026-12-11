(* This file is part of Dream, released under the MIT license. See LICENSE.md
   for details, or visit https://github.com/camlworks/dream.

   Copyright 2021 Anton Bachin *)



let () =
  ignore Initialize.require



let set_flash_cookie message =
  let request = Dream.request "" in
  let response = Dream.response "" in
  let handler request =
    Dream.add_flash_message request "Info" message;
    Lwt.return response
  in
  Dream.test (Dream.flash handler) request
  |> fun response -> Dream.header response "Set-Cookie"

let show message =
  match set_flash_cookie message with
  | None -> print_endline "<none>"
  | Some _ -> print_endline "Set-Cookie present"

let%expect_test "flash messages within the cookie limit are stored" =
  show (String.make 2900 'a');
  [%expect {| Set-Cookie present |}]

let%expect_test "oversized flash messages do not fail the response" =
  show (String.make 4000 'a');
  [%expect {| <none> |}]
