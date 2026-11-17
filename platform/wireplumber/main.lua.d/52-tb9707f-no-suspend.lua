-- Keep the ALSA sink out of auto-suspend.
--
-- With suspend enabled, a stream that starts while the sink is idle can end up
-- corked: PipeWire waits for the sink to resume, the sink waits for a stream
-- to play, and the result is VLC advancing through the file in complete
-- silence (observed 2026-11-17, sink input "Corked: yes", sink "IDLE").
-- Disabling the suspend timeout costs an idle DAC and avoids the deadlock.
rule = {
  matches = {
    { { "node.name", "matches", "alsa_output.platform-sound.*" } },
    { { "media.class", "equals", "Audio/Sink" } },
  },
  apply_properties = {
    ["session.suspend-timeout-seconds"] = 0,
  },
}
table.insert(alsa_monitor.rules, rule)
