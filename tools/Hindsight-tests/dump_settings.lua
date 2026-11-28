-- dump_settings.lua: print every string the Settings tab draws (a tool, not a harness)
local P = dofile("b_prelude.lua")
if P.NS.Frame then P.NS.Frame:Show() end
local txt = P.draw("SETTINGS")
io.write(txt, "\n")
