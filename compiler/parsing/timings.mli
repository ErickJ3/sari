(** Wall time per compiler phase, for measuring the compiler. Set [SARI_TIMINGS]
    in the environment to turn it on; it then prints the totals of each phase on
    standard error at exit, one line each:

    {v
    timing loading 0.0123 s 1 call
    timing typing 0.0456 s 1 call
    timing total 0.0610 s
    timing peak-heap 12.3 MiB
    v} *)

val enabled : bool

val measure : string -> (unit -> 'a) -> 'a
(** [measure phase f] is [f ()], its wall time added to the total of [phase].
    Phases are printed in the order they first ran. *)

val measure_each : string -> string -> (unit -> 'a) -> 'a
(** Like [measure], and also prints [timing PHASE SECONDS s DETAIL] as soon as
    [f] returns. *)

val print_each : string -> float -> string -> unit
(** [print_each phase seconds detail] prints the line of [measure_each] without
    adding to the total of [phase], for work timed elsewhere. *)
