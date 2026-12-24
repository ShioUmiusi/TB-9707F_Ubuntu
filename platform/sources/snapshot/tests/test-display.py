import os,sys,subprocess
from gi.repository import Gio,GLib
name="org.gnome.Mutter.DisplayConfig"
path="/org/gnome/Mutter/DisplayConfig"
assert os.environ["XDG_RUNTIME_DIR"].startswith("/tmp/tmp.") and os.stat(os.environ["XDG_RUNTIME_DIR"]).st_uid == os.getuid()
assert os.environ.get("TB9707F_PRIVATE_TEST")=="1" and "/run/user/1000/bus" not in os.environ["DBUS_SESSION_BUS_ADDRESS"]
c=Gio.bus_get_sync(Gio.BusType.SESSION,None)
sig="(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})"
xml=f'<node><interface name="{name}"><method name="GetCurrentState"><arg type="u" direction="out"/><arg type="a((ssss)a(siiddada{{sv}})a{{sv}})" direction="out"/><arg type="a(iiduba(ssss)a{{sv}})" direction="out"/><arg type="a{{sv}}" direction="out"/></method><method name="Next"/><signal name="MonitorsChanged"/></interface></node>'
node=Gio.DBusNodeInfo.new_for_xml(xml)
serial=1
def on_call(bus,sender,obj,interface,method,args,call):
    global serial
    if method=="Next":
        serial+=1
        call.return_value(None)
        bus.emit_signal(None,path,name,"MonitorsChanged",None)
    else:
        rows=[(0,0,1.0,0,True,[("DP-1","x","x","x")],{}),(0,0,2.0,serial%4,False,[("DSI-1","x","x","x")],{})]
        call.return_value(GLib.Variant(sig,(serial,[],rows,{})))
c.register_object(path,node.interfaces[0],on_call,None,None)
r=c.call_sync("org.freedesktop.DBus","/org/freedesktop/DBus","org.freedesktop.DBus","RequestName",GLib.Variant("(su)",(name,4)),None,0,2000,None)
assert r.unpack()==(1,)
loop=GLib.MainLoop()
p=Gio.Subprocess.new([sys.argv[1],"preview_orientation::tests","--include-ignored","--test-threads=1","--nocapture"],Gio.SubprocessFlags.NONE)
def done(proc,result):
    proc.wait_finish(result)
    loop.quit()
p.wait_async(None,done)
loop.run()
sys.exit(0 if p.get_successful() else 1)
