param([Parameter(Mandatory,Position=0)][string]$Path,[Parameter(Mandatory)][string]$Library)
$ErrorActionPreference = 'Stop'
if (-not ('TestLua51' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TestLua51 {
    private const string Lib = @"$( (Resolve-Path -LiteralPath $Library).Path.Replace('"','""') )";
    [DllImport(Lib)] static extern IntPtr luaL_newstate();
    [DllImport(Lib)] static extern int luaL_loadfile(IntPtr state, string path);
    [DllImport(Lib)] static extern void luaL_openlibs(IntPtr state);
    [DllImport(Lib)] static extern int lua_pcall(IntPtr state, int nargs, int nresults, int errfunc);
    [DllImport(Lib)] static extern IntPtr lua_tolstring(IntPtr state, int i, out UIntPtr len);
    [DllImport(Lib)] static extern void lua_close(IntPtr state);
    public static string Run(string path) {
        IntPtr state = luaL_newstate();
        if (state == IntPtr.Zero) throw new Exception("luaL_newstate failed");
        try {
            luaL_openlibs(state);
            int rc = luaL_loadfile(state, path);
            if (rc == 0) rc = lua_pcall(state, 0, 1, 0);
            UIntPtr len;
            string value = Marshal.PtrToStringUTF8(lua_tolstring(state, -1, out len));
            if (rc != 0) throw new Exception(value ?? "Lua error");
            return value;
        } finally {
            lua_close(state);
        }
    }
}
"@
}
$previousDir = [System.Environment]::CurrentDirectory
try {
    [System.Environment]::CurrentDirectory = $PWD.ProviderPath
    [TestLua51]::Run((Resolve-Path -LiteralPath $Path).ProviderPath)
} finally {
    [System.Environment]::CurrentDirectory = $previousDir
}
