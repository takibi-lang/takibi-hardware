(* Print an RV32 core with its RVFI record as Verilog, module [rv32_rvfi],
   for riscv-formal (formal/rv32, formal/rv32p).

   rvfi_verilog.exe          the base multi-cycle core (takibi #1690) with
                             the barrel shifter (shifts finish in Execute,
                             which keeps the bounded-model-check depth
                             low); no Zicsr, M, A or S
   rvfi_verilog.exe pipeline the pipelined core (takibi #1915, the #32
                             configuration: M, A, Zifencei, machine Zicsr)
                             with separate instruction and data ports,
                             M results in riscv-formal's ALTOPS form
                             (see pipeline.ml), and the RVFI CSR
                             fields (takibi #1917)
   rvfi_verilog.exe zicsr    the multi-cycle core with machine Zicsr and
                             the RVFI CSR fields, for the csrw and
                             csr_ill checks (formal/rv32z, takibi #1917)

   EXPERIMENT=rvfi-planted-sub plants a bug in the multi-cycle core (SUB
   computes ADD, see core.ml); EXPERIMENT=rvfi-planted-bypass plants one in
   the pipeline (EX does not forward C's result to rs2, see pipeline.ml);
   EXPERIMENT=rvfi-planted-hang plants a hang and EXPERIMENT=rvfi-planted-csr
   two Zicsr bugs in either core.
   They are the negative controls that the checks must fail.

   HardCaml memories have no initial value, so, as ip/mcu/gen/rtl_init.ml
   does for the boards (B-0014), an initial block zeroes each register file
   copy after its declaration: block RAM is zero after configuration, and
   x0 is never written, so it reads as that zero. *)
open! Base
open! Hardcaml

module Pipeline_o = struct
  type 'a t =
    { pipeline : 'a Rv32.Pipeline.O.t
    ; rvfi : 'a Rv32.Core.Rvfi.t [@rtlprefix "rvfi_"]
    ; csr : 'a Rv32.Core.Rvfi_csr.t [@rtlprefix "rvfi_csr_"]
    }
  [@@deriving hardcaml]
end

module Zicsr_o = struct
  type 'a t =
    { core : 'a Rv32.Core.O.t [@rtlprefix "core_"]
    ; rvfi : 'a Rv32.Core.Rvfi.t [@rtlprefix "rvfi_"]
    ; csr : 'a Rv32.Core.Rvfi_csr.t [@rtlprefix "rvfi_csr_"]
    }
  [@@deriving hardcaml]
end

module O = struct
  type 'a t =
    { core : 'a Rv32.Core.O.t [@rtlprefix "core_"]
    ; rvfi : 'a Rv32.Core.Rvfi.t [@rtlprefix "rvfi_"]
    }
  [@@deriving hardcaml]
end

let multi_cycle scope =
  let module C = Circuit.With_interface (Rv32.Core.I) (O) in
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
  C.create_exn ~name:"rv32_rvfi" create, 1

let multi_cycle_zicsr scope =
  let module C = Circuit.With_interface (Rv32.Core.I) (Zicsr_o) in
  let create (i : _ Rv32.Core.I.t) =
    let rvfi = ref None
    and csr = ref None in
    let core =
      Rv32.Core.create
        ~barrel_shift:true
        ~zicsr:true
        ~rvfi:(fun r -> rvfi := Some r)
        ~rvfi_csr:(fun r -> csr := Some r)
        ~base:Rv32i
        scope
        i
    in
    { Zicsr_o.core; rvfi = Option.value_exn !rvfi; csr = Option.value_exn !csr }
  in
  C.create_exn ~name:"rv32_rvfi" create, 1

let pipeline scope =
  let module C = Circuit.With_interface (Rv32.Pipeline.I) (Pipeline_o) in
  let create (i : _ Rv32.Pipeline.I.t) =
    let rvfi = ref None
    and csr = ref None in
    let pipeline =
      Rv32.Pipeline.create
        ~rvfi:(fun r -> rvfi := Some r)
        ~rvfi_csr:(fun r -> csr := Some r)
        ~altops:true
        ~base:Rv32i
        scope
        i
    in
    { Pipeline_o.pipeline; rvfi = Option.value_exn !rvfi; csr = Option.value_exn !csr }
  in
  C.create_exn ~name:"rv32_rvfi" create, 2

let () =
  let scope = Scope.create ~flatten_design:true () in
  let circuit, regfiles =
    match Sys.get_argv () with
    | [| _ |] -> multi_cycle scope
    | [| _; "pipeline" |] -> pipeline scope
    | [| _; "zicsr" |] -> multi_cycle_zicsr scope
    | _ -> failwith "usage: rvfi_verilog.exe [pipeline | zicsr]"
  in
  let buffer = Buffer.create 65536 in
  Rtl.output ~output_mode:(To_buffer buffer) Verilog circuit;
  let zeroed = ref 0 in
  String.split_lines (Buffer.contents buffer)
  |> List.iter ~f:(fun line ->
    Stdio.print_endline line;
    match String.chop_prefix (String.strip line) ~prefix:"reg [31:0] regfile" with
    | Some rest when String.is_suffix rest ~suffix:"];" ->
      let name = "regfile" ^ String.prefix rest (String.index_exn rest '[') in
      let last =
        Int.of_string
          (String.chop_suffix_exn (String.drop_prefix rest (String.index_exn rest ':' + 1)) ~suffix:"];")
      in
      Int.incr zeroed;
      Stdio.printf
        "    initial begin : regfile_init_%d\n\
        \        integer k;\n\
        \        for (k = 0; k <= %d; k = k + 1) %s[k] = 32'd0;\n\
        \    end\n"
        !zeroed
        last
        name
    | _ -> ());
  if !zeroed <> regfiles
  then Printf.failwithf "expected %d register files, found %d" regfiles !zeroed ()
;;
