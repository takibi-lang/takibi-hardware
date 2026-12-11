(* Prints the framebuffer contract (Fb.Fb_contract) for takibi (#1628):

     contract.exe tkb    the Takibi source file takibi checks in *)
open! Base
open Stdio

let () =
  match Sys.get_argv () with
  | [| _; "tkb" |] -> Out_channel.output_string stdout (Fb.Fb_contract.to_tkb ())
  | _ ->
    eprintf "usage: contract.exe tkb\n";
    Stdlib.exit 2
;;
