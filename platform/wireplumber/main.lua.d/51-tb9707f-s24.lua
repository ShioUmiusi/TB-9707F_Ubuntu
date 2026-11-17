-- Ask PipeWire for 24-bit samples on the Analogue sink.
--
-- The WCD9385 headphone path and the CS35L45 amplifiers both handle 24 bits.
-- What the DSP cannot do is a 32 valid-bit stream: the AFE port refuses to
-- start and the PCM ends up busy with hw_ptr frozen.  PipeWire picks S32LE for
-- its internal format unless told otherwise, so the format is pinned here.
--
-- A second constraint lives in tb9707f-jack, not here: exactly one front-end
-- route may be connected at a time.  With both the headphone and the speaker
-- branch attached, the codec takes no SoundWire frames while the jack is
-- empty, the shared ASM session stalls two periods in and every stream on the
-- PCM then fails.  history.md 9.196, 9.211.
rule = {
  matches = {
    { { "node.name", "matches", "alsa_output.platform-sound.*" } },
  },
  apply_properties = {
    ["audio.format"] = "S24LE",
  },
}
table.insert(alsa_monitor.rules, rule)
