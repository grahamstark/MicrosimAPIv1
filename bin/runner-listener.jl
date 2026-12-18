#=
start the microapi job runner
version for systemd
Claude helped ...
=#
import MicrosimAPIv1 as msa
msa.create_logger( "listener-live")
tasks = msa.create_scotben_queues(2)
# microapi (spec 0.2) runs: the editions must be registered first
msa.initialise_microapi!()
append!( tasks, msa.create_v2_queues(2) )
msa.watch_handlers(tasks)
