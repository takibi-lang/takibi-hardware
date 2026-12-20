(* Print the bare RV32I core with its RVFI record (takibi #1690) as Verilog,
   module [rv32_rvfi], for riscv-formal (formal/rv32). The configuration is
   the base multi-cycle core with the barrel shifter (shifts finish in
   Execute, which keeps the bounded-model-check depth low); no Zicsr, M, A
   or S.

   EXPERIMENT=rvfi-planted-sub plants a bug in the core (SUB computes ADD,
   see core.ml), the negative control that the checks must fail.

   HardCaml memories have no initial value, so, as ip/mcu/gen/rtl_init.ml
   does for the boards (B-0014), an initial block zeroes the register file
   after its declaration: block RAM is zero after configuration, and x0 is
   never written, so it reads as that zero. *)
open! Base
open! Hardcaml

module O = struct
  type 'a t =
    { core : 'a Rv32.Core.O.t [@rtlprefix "core_"]
    ; rvfi : 'a Rv32.Core.Rvfi.t [@rtlprefix "rvfi_"]
    }
  [@@deriving hardcaml]
end

let () =
  let module C = Circuit.With_interface (Rv32.Core.I) (O) in
  let scope = Scope.create ~flatten_design:true () in
  let create (i : _ Rv32.Core.I.t) =
    let rvfi = ref None in
    let core =
      Rv32.Core.create
        ~barrel_shift:true
        ~rvfi:(fun r -> rvfi := Some r)
        ~base:Rv32i
        scope
        i
    in
    { O.core; rvfi = Option.value_exn !rvfi }
  in
  let buffer = Buffer.create 65536 in
  Rtl.output ~output_mode:(To_buffer buffer) Verilog (C.create_exn ~name:"rv32_rvfi" create);
  let zeroed = ref 0 in
  String.split_lines (Buffer.contents buffer)
  |> List.iter ~f:(fun line ->
    Stdio.print_endline line;
    match String.chop_prefix (String.strip line) ~prefix:"reg [31:0] regfile[0:" with
    | Some rest ->
      let last = Int.of_string (String.chop_suffix_exn rest ~suffix:"];") in
      Int.incr zeroed;
      Stdio.printf
        "    initial begin : regfile_init\n\
        \        integer k;\n\
        \        for (k = 0; k <= %d; k = k + 1) regfile[k] = 32'd0;\n\
        \    end\n"
        last
    | None -> ());
  if !zeroed <> 1 then Printf.failwithf "expected 1 register file, found %d" !zeroed ()
;;
