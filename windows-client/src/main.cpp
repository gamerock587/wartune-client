#include <windows.h>
#include <commctrl.h>
#include <shlobj.h>
#include <shellapi.h>
#include <gdiplus.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>
#include <io.h>
#include <fcntl.h>
#include <iostream>
#include <sstream>
#include <thread>
#include <algorithm>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using View = void*;
using Str = void*;
using Js = int64_t;
using TitleCallback = void(__cdecl*)(View, void*, Str);
using PopupCallback = View(__cdecl*)(View, void*, int, Str, const void*);
using NavigationCallback = bool(__cdecl*)(View, void*, int, Str);
using LoadCallback = void(__cdecl*)(View, void*, Str, int, Str);
using RequestCallback = bool(__cdecl*)(View, void*, const char*, void*);
using ResponseCallback = void(__cdecl*)(View, void*, const char*, void*, void*, int);
using AlertCallback = void(__cdecl*)(View, void*, Str);
using ConfirmCallback = bool(__cdecl*)(View, void*, Str);

// Minimal declarations from the public MiniBlink C ABI (weolar/miniblink49).
// Load the user's installed runtime; no proprietary engine or Flash binaries ship here.
struct Engine {
    HMODULE dll = nullptr;
#define API(ret, name, ...) ret(__cdecl* name)(__VA_ARGS__) = nullptr
    API(void, wkeInitialize);
    API(View, wkeCreateWebWindow, int, HWND, int, int, int, int);
    API(void, wkeDestroyWebWindow, View);
    API(HWND, wkeGetWindowHandle, View);
    API(void, wkeMoveWindow, View, int, int, int, int);
    API(void, wkeShowWindow, View, bool);
    API(void, wkeLoadURL, View, const char*);
    API(void, wkeReload, View);
    API(BOOL, wkeGoBack, View);
    API(void, wkeSetCookieEnabled, View, bool);
    API(void, wkeSetCookieJarFullPath, View, const wchar_t*);
    API(void, wkePerformCookieCommand, View, int);
    API(void, wkeSetLocalStorageFullPath, View, const wchar_t*);
    API(void, wkeSetNpapiPluginsEnabled, View, bool);
    API(void, wkeAddPluginDirectory, View, const wchar_t*);
    API(void, wkeSetDebugConfig, View, const char*, const char*);
    API(void, wkeSetZoomFactor, View, float);
    API(void, wkeOnTitleChanged, View, TitleCallback, void*);
    API(void, wkeOnCreateView, View, PopupCallback, void*);
    API(void, wkeOnNavigation, View, NavigationCallback, void*);
    API(void, wkeOnLoadingFinish, View, LoadCallback, void*);
    API(const char*, wkeGetString, Str);
    API(const wchar_t*, wkeGetStringW, Str);
    API(const char*, wkeGetURL, View);
    API(Js, wkeRunJS, View, const char*);
    API(void*, wkeGlobalExec, View);
    API(const char*, jsToString, void*, Js);
    API(void, wkePaint, View, void*, int);
    API(void, wkeRepaintIfNeeded, View);
    API(void, wkeSetDirty, View, bool);
    API(BOOL, wkeFireMouseEvent, View, unsigned int, int, int, unsigned int);
    API(BOOL, wkeFireMouseWheelEvent, View, int, int, int, unsigned int);
    API(BOOL, wkeFireKeyDownEvent, View, unsigned int, unsigned int, bool);
    API(BOOL, wkeFireKeyUpEvent, View, unsigned int, unsigned int, bool);
    API(BOOL, wkeFireKeyPressEvent, View, unsigned int, unsigned int, bool);
    API(void, wkeOnLoadUrlBegin, View, RequestCallback, void*);
    API(void, wkeOnLoadUrlEnd, View, ResponseCallback, void*);
    API(void, wkeNetHookRequest, void*);
    API(void, wkeNetSetData, void*, void*, int);
    API(void, wkeOnAlertBox, View, AlertCallback, void*);
    API(void, wkeOnConfirmBox, View, ConfirmCallback, void*);
#undef API

    void load(const fs::path& path) {
        dll = LoadLibraryExW(path.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
        if (!dll) throw std::runtime_error("Could not load the installed 32-bit MiniBlink runtime (node.dll).");
#define LOAD(name) name = reinterpret_cast<decltype(name)>(GetProcAddress(dll, #name)); if (!name) throw std::runtime_error("Runtime is missing " #name)
        LOAD(wkeInitialize); LOAD(wkeCreateWebWindow); LOAD(wkeDestroyWebWindow);
        LOAD(wkeGetWindowHandle); LOAD(wkeMoveWindow); LOAD(wkeShowWindow);
        LOAD(wkeLoadURL); LOAD(wkeReload); LOAD(wkeGoBack);
        LOAD(wkeSetCookieEnabled); LOAD(wkeSetCookieJarFullPath); LOAD(wkePerformCookieCommand);
        LOAD(wkeSetLocalStorageFullPath); LOAD(wkeSetNpapiPluginsEnabled); LOAD(wkeAddPluginDirectory);
        LOAD(wkeSetDebugConfig); LOAD(wkeSetZoomFactor); LOAD(wkeOnTitleChanged);
        LOAD(wkeOnCreateView); LOAD(wkeOnNavigation); LOAD(wkeOnLoadingFinish);
        LOAD(wkeGetString); LOAD(wkeGetStringW); LOAD(wkeGetURL);
        LOAD(wkeRunJS); LOAD(wkeGlobalExec); LOAD(jsToString);
        LOAD(wkePaint); LOAD(wkeFireMouseEvent); LOAD(wkeFireMouseWheelEvent);
        LOAD(wkeRepaintIfNeeded); LOAD(wkeSetDirty);
        LOAD(wkeFireKeyDownEvent); LOAD(wkeFireKeyUpEvent); LOAD(wkeFireKeyPressEvent);
        LOAD(wkeOnLoadUrlBegin); LOAD(wkeOnLoadUrlEnd); LOAD(wkeNetHookRequest); LOAD(wkeNetSetData);
        LOAD(wkeOnAlertBox); LOAD(wkeOnConfirmBox);
#undef LOAD
    }
} engine;

struct Window {
    HWND handle = nullptr, status = nullptr;
    View view = nullptr;
    std::vector<HWND> buttons;
    float zoom = 1;
    bool fullscreen = false;
    WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
};
std::vector<std::unique_ptr<Window>> windows;
fs::path runtimePath, profilePath, pluginPath;
std::string gameUrl = "https://7.wan.com/game/play?sid=783";
std::wstring testMode;
bool streamWorker = false, streamTest = false;
bool streamFrames = true;
constexpr int streamWidth = 1280, streamHeight = 720;
Window* streamWindow = nullptr;
HFONT uiFont;
int openWindows = 0, testTicks = 0, exitCode = 0;
std::string cookieSnapshot;
constexpr UINT BACK = 100, GAME = 101, RELOAD = 102, ZOOM_OUT = 103,
    ZOOM_IN = 104, FULLSCREEN = 105, PROFILE = 106;

std::string utf8(const std::wstring& value) {
    int n = WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
    std::string result(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), n, nullptr, nullptr);
    return result;
}
std::wstring wide(const std::string& value) {
    int n = MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
    std::wstring result(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), n);
    return result;
}
void status(Window* w, const wchar_t* message) { SetWindowTextW(w->status, message); }
void readSessionCookies() {
    // MiniBlink's initial CURL cookie session rewrites the file without session
    // cookies. Preserve the original jar until initialization has completed.
    // Reload the native format to retain HttpOnly, Secure, host/path and expiry.
    std::ifstream jar(profilePath / L"cookies.dat", std::ios::binary);
    cookieSnapshot.assign(std::istreambuf_iterator<char>(jar), std::istreambuf_iterator<char>());
}
void save(Window* w) {
    if (!w->view) return;
    engine.wkePerformCookieCommand(w->view, 2); // Includes session cookies, with their original expiry.
    engine.wkeSetDebugConfig(w->view, "saveDiskCache", "1");
}
void layout(Window* w) {
    if (streamWorker) {
        if (w->view) engine.wkeMoveWindow(w->view, 0, 0, streamWidth, streamHeight);
        return;
    }
    RECT r; GetClientRect(w->handle, &r);
    int bar = w->fullscreen ? 0 : 46;
    for (HWND button : w->buttons) ShowWindow(button, w->fullscreen ? SW_HIDE : SW_SHOW);
    ShowWindow(w->status, w->fullscreen ? SW_HIDE : SW_SHOW);
    if (w->status) MoveWindow(w->status, 8, std::max(0L, r.bottom - 24), std::max(0L, r.right - 16), 22, TRUE);
    if (w->view) engine.wkeMoveWindow(w->view, 0, bar, r.right, std::max(0L, r.bottom - bar - (w->fullscreen ? 0 : 24)));
}
void toggleFullscreen(Window* w) {
    w->fullscreen = !w->fullscreen;
    if (w->fullscreen) {
        GetWindowPlacement(w->handle, &w->placement);
        MONITORINFO monitor{sizeof(MONITORINFO)};
        GetMonitorInfoW(MonitorFromWindow(w->handle, MONITOR_DEFAULTTONEAREST), &monitor);
        SetWindowLongPtrW(w->handle, GWL_STYLE, WS_POPUP | WS_VISIBLE | WS_CLIPCHILDREN);
        SetWindowPos(w->handle, HWND_TOP, monitor.rcMonitor.left, monitor.rcMonitor.top,
            monitor.rcMonitor.right - monitor.rcMonitor.left, monitor.rcMonitor.bottom - monitor.rcMonitor.top,
            SWP_FRAMECHANGED);
    } else {
        SetWindowLongPtrW(w->handle, GWL_STYLE, WS_OVERLAPPEDWINDOW | WS_VISIBLE | WS_CLIPCHILDREN);
        SetWindowPlacement(w->handle, &w->placement);
        SetWindowPos(w->handle, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
    }
    layout(w);
}
void __cdecl titleChanged(View, void* param, Str title) {
    auto w = static_cast<Window*>(param);
    std::wstring text = engine.wkeGetStringW(title);
    text += L" — Wartune Desktop";
    SetWindowTextW(w->handle, text.c_str());
}
bool __cdecl navigation(View, void* param, int, Str url) {
    std::string address = engine.wkeGetString(url);
    if (!testMode.empty()) {
        std::ofstream(profilePath / L"navigation-test.txt", std::ios::app) << address.substr(0, address.find('?')) << "\n";
    }
    bool allowed = address.rfind("https://", 0) == 0 || address.rfind("http://", 0) == 0 || address == "about:blank";
    status(static_cast<Window*>(param), allowed ? L"Loading…  •  Login session is saved automatically" : L"This link cannot open inside the game client.");
    return allowed;
}
void __cdecl loaded(View view, void* param, Str url, int result, Str) {
    // Subframe/advert failures must not replace a working game's status.
    if (std::string(engine.wkeGetString(url)) != engine.wkeGetURL(view)) return;
    status(static_cast<Window*>(param), result == 0
        ? L"Ready  •  Login session is saved automatically  •  F11 fullscreen"
        : L"Page could not load. Check the connection, then click Reload.");
}
Window* createWindow(const std::string& url, bool navigate);
bool __cdecl remoteRequest(View, void*, const char* url, void* job) {
    if (std::string(url).find("shenqu.js") != std::string::npos) engine.wkeNetHookRequest(job);
    return false;
}
void __cdecl remoteResponse(View, void*, const char* url, void* job, void* data, int length) {
    if (std::string(url).find("shenqu.js") == std::string::npos || length <= 0) return;
    std::string script(static_cast<char*>(data), length);
    const std::string original = "params['wmode'] = \"direct\";";
    auto pos = script.find(original);
    if (pos != std::string::npos) {
        script.replace(pos, original.size(), "params['wmode'] = \"opaque\";");
        engine.wkeNetSetData(job, script.data(), static_cast<int>(script.size()));
    }
}
void __cdecl remoteAlert(View, void* param, Str message) {
    auto w = static_cast<Window*>(param);
    auto text = std::make_unique<std::wstring>(engine.wkeGetStringW(message));
    if (PostMessageW(w->handle, WM_APP + 11, 0, reinterpret_cast<LPARAM>(text.get()))) text.release();
}
bool __cdecl remoteConfirm(View view, void* param, Str message) {
    remoteAlert(view, param, message);
    return false;
}
View __cdecl popup(View, void*, int, Str url, const void*) {
    std::string address = engine.wkeGetString(url);
    if (address.rfind("http://", 0) != 0 && address.rfind("https://", 0) != 0 && address != "about:blank") return nullptr;
    // A real second view preserves window.opener for login/launcher flows.
    return createWindow(address, false)->view;
}

void captureFrame(Window* w) {
    if (!w->view || w != streamWindow || !streamFrames) return;
    HDC dc = CreateCompatibleDC(nullptr);
    BITMAPINFO info{}; info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = streamWidth; info.bmiHeader.biHeight = -streamHeight;
    info.bmiHeader.biPlanes = 1; info.bmiHeader.biBitCount = 32; info.bmiHeader.biCompression = BI_RGB;
    void* pixels = nullptr;
    HBITMAP dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (!dib) { DeleteDC(dc); return; }
    HGDIOBJ old = SelectObject(dc, dib);
    engine.wkeSetDirty(w->view, true);
    engine.wkeRepaintIfNeeded(w->view);
    engine.wkePaint(w->view, pixels, streamWidth * 4);
    struct Children { HWND browser; HDC dc; } children{engine.wkeGetWindowHandle(w->view), dc};
    EnumChildWindows(children.browser, [](HWND child, LPARAM value)->BOOL {
        auto c = reinterpret_cast<Children*>(value);
        RECT r; GetClientRect(child, &r);
        POINT origin{}; MapWindowPoints(child, c->browser, &origin, 1);
        int saved = SaveDC(c->dc);
        SetViewportOrgEx(c->dc, origin.x, origin.y, nullptr);
        IntersectClipRect(c->dc, 0, 0, r.right, r.bottom);
        SendMessageW(child, WM_PRINTCLIENT, reinterpret_cast<WPARAM>(c->dc), PRF_CLIENT);
        RestoreDC(c->dc, saved);
        return TRUE;
    }, reinterpret_cast<LPARAM>(&children));
    Gdiplus::Bitmap bitmap(streamWidth, streamHeight, streamWidth * 4, PixelFormat32bppRGB, static_cast<BYTE*>(pixels));
    CLSID jpeg{0x557cf401, 0x1a04, 0x11d3, {0x9a, 0x73, 0, 0, 0xf8, 0x1e, 0xf3, 0x2e}};
    ULONG quality = 72;
    Gdiplus::EncoderParameters params{}; params.Count = 1;
    params.Parameter[0] = {Gdiplus::EncoderQuality, 1, Gdiplus::EncoderParameterValueTypeLong, &quality};
    IStream* output = nullptr;
    if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &output))) {
        if (bitmap.Save(output, &jpeg, &params) == Gdiplus::Ok) {
            STATSTG stat{}; output->Stat(&stat, STATFLAG_NONAME);
            uint32_t length = stat.cbSize.LowPart;
            HGLOBAL buffer; GetHGlobalFromStream(output, &buffer);
            void* bytes = GlobalLock(buffer);
            std::cout.write(reinterpret_cast<char*>(&length), 4);
            std::cout.write(static_cast<char*>(bytes), length); std::cout.flush();
            GlobalUnlock(buffer);
        }
        output->Release();
    }
    SelectObject(dc, old); DeleteObject(dib); DeleteDC(dc);
}
void remoteInput(Window* w, const std::string& command) {
    std::istringstream line(command); std::string kind; int x = 0, y = 0, value = 0;
    line >> kind >> x >> y >> value;
    x = std::clamp(x, 0, streamWidth - 1); y = std::clamp(y, 0, streamHeight - 1);
    if (kind == "down" || kind == "up" || kind == "move")
        engine.wkeFireMouseEvent(w->view, kind == "down" ? WM_LBUTTONDOWN : kind == "up" ? WM_LBUTTONUP : WM_MOUSEMOVE,
            x, y, kind == "up" ? 0 : MK_LBUTTON);
    else if (kind == "wheel") engine.wkeFireMouseWheelEvent(w->view, x, y, std::clamp(value, -1200, 1200), 0);
    else if (kind == "key") {
        engine.wkeFireKeyDownEvent(w->view, x, 0, false);
        engine.wkeFireKeyUpEvent(w->view, x, 0, false);
    } else if (kind == "text") {
        for (wchar_t character : wide(command.substr(5))) engine.wkeFireKeyPressEvent(w->view, character, 0, false);
    } else if (kind == "reload") engine.wkeReload(w->view);
    else if (kind == "back") engine.wkeGoBack(w->view);
    else if (kind == "pause") streamFrames = false;
    else if (kind == "resume") streamFrames = true;
    else if (kind == "quit") PostMessageW(w->handle, WM_CLOSE, 0, 0);
}
void muteWorkerAudio() {
    // Mute only this engine process, never the user's other Windows applications.
    IMMDeviceEnumerator* enumerator = nullptr;
    IMMDevice* device = nullptr;
    IAudioSessionManager2* manager = nullptr;
    IAudioSessionEnumerator* sessions = nullptr;
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator))) &&
        SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eRender, eMultimedia, &device)) &&
        SUCCEEDED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&manager))) &&
        SUCCEEDED(manager->GetSessionEnumerator(&sessions))) {
        int count = 0; sessions->GetCount(&count);
        for (int i = 0; i < count; ++i) {
            IAudioSessionControl* session = nullptr;
            IAudioSessionControl2* details = nullptr;
            ISimpleAudioVolume* volume = nullptr;
            DWORD pid = 0;
            if (SUCCEEDED(sessions->GetSession(i, &session)) &&
                SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&details))) &&
                SUCCEEDED(details->GetProcessId(&pid)) && pid == GetCurrentProcessId() &&
                SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&volume)))) volume->SetMute(TRUE, nullptr);
            if (volume) volume->Release();
            if (details) details->Release();
            if (session) session->Release();
        }
    }
    if (sessions) sessions->Release();
    if (manager) manager->Release();
    if (device) device->Release();
    if (enumerator) enumerator->Release();
}

void runTest(Window* w) {
    ++testTicks;
    if (testTicks < 6) return; // Allow storage and plugin initialization to settle.
    std::string script = R"JS(return (function(){
      var p = navigator.plugins['Shockwave Flash'];
      return JSON.stringify({
        origin:location.origin,path:location.pathname,
        sessionCookie:document.cookie.indexOf('wartune_test_session=kept')>=0,
        persistentCookie:document.cookie.indexOf('wartune_test_persistent=kept')>=0,
        localStorage:localStorage.getItem('wartune_test_storage')==='kept',
        httpOnlyHidden:document.cookie.indexOf('wartune_test_httponly')<0,
        httpOnlyRestored:location.pathname==='/write'||window.httpOnlyReceived===true,
        flashPlugin:p?p.description:null,
        flashExecuted:window.flashExecuted===true
      });
    })())JS";
    const char* text = engine.jsToString(engine.wkeGlobalExec(w->view), engine.wkeRunJS(w->view, script.c_str()));
    std::string result = text ? text : "{}";
    bool passed = result.find("\"sessionCookie\":true") != std::string::npos &&
        result.find("\"persistentCookie\":true") != std::string::npos &&
        result.find("\"localStorage\":true") != std::string::npos &&
        result.find("\"httpOnlyHidden\":true") != std::string::npos &&
        result.find("\"httpOnlyRestored\":true") != std::string::npos &&
        result.find("\"flashExecuted\":true") != std::string::npos;
    if (!passed && testTicks < 20) return;
    std::ofstream(profilePath / (testMode == L"write" ? "write-result.json" : "read-result.json")) << result;
    exitCode = passed ? 0 : 2;
    PostMessageW(w->handle, WM_CLOSE, 0, 0);
}
LRESULT CALLBACK windowProc(HWND handle, UINT msg, WPARAM wp, LPARAM lp) {
    auto w = reinterpret_cast<Window*>(GetWindowLongPtrW(handle, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
        w = static_cast<Window*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
        w->handle = handle;
        SetWindowLongPtrW(handle, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(w));
    }
    if (!w) return DefWindowProcW(handle, msg, wp, lp);
    switch (msg) {
    case WM_APP + 11: {
        std::unique_ptr<std::wstring> text(reinterpret_cast<std::wstring*>(lp));
        std::string literal;
        for (wchar_t character : *text) { char escaped[7]; sprintf_s(escaped, "\\u%04x", static_cast<unsigned>(character)); literal += escaped; }
        std::string js = "var box=document.createElement('div');box.style.cssText='position:fixed;left:20%;top:30%;width:60%;padding:24px;background:#202030;color:white;z-index:2147483647;font:18px sans-serif';box.textContent='" + literal + "';var button=document.createElement('button');button.textContent='Close';button.onclick=function(){box.remove();};box.appendChild(button);document.body.appendChild(box);";
        if (w->view) engine.wkeRunJS(w->view, js.c_str());
        return 0;
    }
    case WM_APP + 10: {
        std::unique_ptr<std::string> input(reinterpret_cast<std::string*>(lp));
        if (streamWindow && streamWindow->view) remoteInput(streamWindow, *input);
        return 0;
    }
    case WM_SIZE: layout(w); return 0;
    case WM_SETFOCUS: if (w->view) SetFocus(engine.wkeGetWindowHandle(w->view)); return 0;
    case WM_COMMAND:
        switch (LOWORD(wp)) {
        case BACK: engine.wkeGoBack(w->view); break;
        case GAME: engine.wkeLoadURL(w->view, gameUrl.c_str()); break;
        case RELOAD: engine.wkeReload(w->view); break;
        case ZOOM_OUT: w->zoom = std::max(0.5f, w->zoom - 0.1f); engine.wkeSetZoomFactor(w->view, w->zoom); break;
        case ZOOM_IN: w->zoom = std::min(2.0f, w->zoom + 0.1f); engine.wkeSetZoomFactor(w->view, w->zoom); break;
        case FULLSCREEN: toggleFullscreen(w); break;
        case PROFILE: ShellExecuteW(handle, L"open", profilePath.c_str(), nullptr, nullptr, SW_SHOWNORMAL); break;
        }
        return 0;
    case WM_TIMER:
        if (wp == 1) save(w);
        else if (wp == 2) runTest(w);
        else if (wp == 3) captureFrame(w);
        else if (wp == 4) muteWorkerAudio();
        return 0;
    case WM_QUERYENDSESSION: save(w); return TRUE;
    case WM_CLOSE:
        KillTimer(handle, 1); KillTimer(handle, 2); KillTimer(handle, 3); KillTimer(handle, 4);
        save(w);
        if (w->view) { engine.wkeDestroyWebWindow(w->view); w->view = nullptr; }
        DestroyWindow(handle); return 0;
    case WM_DESTROY:
        w->handle = nullptr;
        if (w == streamWindow) {
            streamWindow = nullptr;
            for (auto& other : windows) if (other.get() != w && other->handle) { streamWindow = other.get(); break; }
        }
        if (--openWindows == 0) PostQuitMessage(exitCode);
        return 0;
    }
    return DefWindowProcW(handle, msg, wp, lp);
}
Window* createWindow(const std::string& url, bool navigate) {
    auto state = std::make_unique<Window>();
    Window* w = state.get();
    windows.push_back(std::move(state));
    HWND hwnd = CreateWindowExW(streamWorker ? WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT : 0,
        L"InvntyWartuneDesktop", L"Wartune Desktop", (streamWorker ? WS_POPUP : WS_OVERLAPPEDWINDOW) | WS_CLIPCHILDREN,
        streamWorker ? 0 : CW_USEDEFAULT, streamWorker ? 0 : CW_USEDEFAULT,
        streamWorker ? streamWidth : 1320, streamWorker ? streamHeight : 900,
        nullptr, nullptr, GetModuleHandleW(nullptr), w);
    if (!hwnd) throw std::runtime_error("Could not create the client window.");
    if (streamWorker) SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
    ++openWindows;
    int x = 8;
    struct Button { const wchar_t* title; UINT id; int width; };
    for (const Button& b : {Button{L"Back", BACK, 65}, {L"Play Wartune", GAME, 125}, {L"Reload", RELOAD, 75},
        {L"Zoom −", ZOOM_OUT, 75}, {L"Zoom +", ZOOM_IN, 75}, {L"Fullscreen", FULLSCREEN, 100}, {L"Profile folder", PROFILE, 110}}) {
        HWND button = CreateWindowW(L"BUTTON", b.title, WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON,
            x, 8, b.width, 30, hwnd, reinterpret_cast<HMENU>(b.id), GetModuleHandleW(nullptr), nullptr);
        SendMessageW(button, WM_SETFONT, reinterpret_cast<WPARAM>(uiFont), TRUE);
        w->buttons.push_back(button);
        x += b.width + 6;
    }
    w->status = CreateWindowW(L"STATIC", L"Loading…  •  Login session is saved automatically", WS_CHILD | WS_VISIBLE | SS_LEFT,
        8, 0, 1000, 22, hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
    SendMessageW(w->status, WM_SETFONT, reinterpret_cast<WPARAM>(uiFont), TRUE);
    w->view = engine.wkeCreateWebWindow(2, hwnd, 0, 46, 1300, 790);
    if (!w->view) throw std::runtime_error("MiniBlink could not create a browser view.");
    engine.wkeSetCookieEnabled(w->view, true);
    if (!cookieSnapshot.empty()) {
        std::ofstream jar(profilePath / L"cookies.dat", std::ios::binary | std::ios::trunc);
        jar.write(cookieSnapshot.data(), static_cast<std::streamsize>(cookieSnapshot.size()));
        if (!jar) throw std::runtime_error("Could not restore the saved login session.");
        jar.close();
        cookieSnapshot.clear(); // Never replay old sessions into subsequent popup windows.
    }
    engine.wkePerformCookieCommand(w->view, 3);
    engine.wkeOnTitleChanged(w->view, titleChanged, w);
    engine.wkeOnNavigation(w->view, navigation, w);
    engine.wkeOnCreateView(w->view, popup, w);
    engine.wkeOnLoadingFinish(w->view, loaded, w);
    if (streamWorker) {
        engine.wkeOnLoadUrlBegin(w->view, remoteRequest, w);
        engine.wkeOnLoadUrlEnd(w->view, remoteResponse, w);
        engine.wkeOnAlertBox(w->view, remoteAlert, w);
        engine.wkeOnConfirmBox(w->view, remoteConfirm, w);
    }
    engine.wkeShowWindow(w->view, true);
    layout(w);
    if (streamWorker) {
        for (HWND button : w->buttons) ShowWindow(button, SW_HIDE);
        ShowWindow(w->status, SW_HIDE);
        streamWindow = w;
        SetTimer(hwnd, 3, 100, nullptr);
        SetTimer(hwnd, 4, 500, nullptr);
    }
    ShowWindow(hwnd, streamWorker ? SW_SHOWNOACTIVATE : testMode.empty() ? SW_SHOW : SW_HIDE);
    UpdateWindow(hwnd);
    SetTimer(hwnd, 1, 15000, nullptr);
    if (!testMode.empty()) SetTimer(hwnd, 2, 1000, nullptr);
    if (navigate) engine.wkeLoadURL(w->view, url.c_str());
    return w;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    try {
        int argc;
        LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
        for (int i = 1; i < argc; ++i) {
            if (std::wstring(argv[i]) == L"--self-test-write") testMode = L"write";
            if (std::wstring(argv[i]) == L"--self-test-read") testMode = L"read";
            if (std::wstring(argv[i]) == L"--stream-worker") streamWorker = true;
            if (std::wstring(argv[i]) == L"--stream-test") { streamWorker = true; streamTest = true; }
        }
        LocalFree(argv);
        PWSTR local = nullptr;
        if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local))) throw std::runtime_error("Local application storage is unavailable.");
        profilePath = fs::path(local) / L"Invnty" / (streamTest ? L"WartuneStream-Test" : streamWorker ? L"WartuneDesktop-Remote" : testMode.empty() ? L"WartuneDesktop" : L"WartuneDesktop-Test");
        CoTaskMemFree(local);
        fs::create_directories(profilePath / L"Storage");
        fs::create_directories(profilePath / L"Cache");
        if (streamWorker && !streamTest && !fs::exists(profilePath / L"cookies.dat")) {
            std::error_code ignored;
            fs::copy_file(profilePath.parent_path() / L"WartuneDesktop" / L"cookies.dat", profilePath / L"cookies.dat", ignored);
        }
        // One process per profile prevents competing engines from overwriting the login jar.
        std::wstring mutexName = std::wstring(L"Local\\InvntyWartuneDesktop") + (streamTest ? L"StreamTest" : streamWorker ? L"Remote" : testMode.empty() ? L"" : L"Test");
        HANDLE mutex = CreateMutexW(nullptr, TRUE, mutexName.c_str());
        if (GetLastError() == ERROR_ALREADY_EXISTS) {
            if (!streamWorker) MessageBoxW(nullptr, L"Wartune Desktop is already open. Use its existing window.", L"Wartune Desktop", MB_OK);
            if (mutex) CloseHandle(mutex);
            return 0;
        }
        fs::path config = profilePath / L"launcher.ini";
        if (!fs::exists(config)) {
            WritePrivateProfileStringW(L"Launcher", L"RuntimePath", L"C:\\Program Files (x86)\\7Road\\wan\\wartune", config.c_str());
            WritePrivateProfileStringW(L"Launcher", L"GameUrl", wide(gameUrl).c_str(), config.c_str());
        }
        wchar_t value[2048];
        GetPrivateProfileStringW(L"Launcher", L"RuntimePath", L"", value, 2048, config.c_str());
        runtimePath = value;
        if (!runtimePath.is_absolute() || !fs::exists(runtimePath / L"node.dll") || !fs::exists(runtimePath / L"plugins" / L"npswf32-11.5.dll"))
            throw std::runtime_error("The official Wartune runtime was not found. Install the 7Road client, or set RuntimePath in the profile's launcher.ini.");
        GetPrivateProfileStringW(L"Launcher", L"GameUrl", wide(gameUrl).c_str(), value, 2048, config.c_str());
        gameUrl = utf8(value);
        if (gameUrl.rfind("https://", 0) != 0) throw std::runtime_error("GameUrl must start with https://.");
        fs::current_path(profilePath);
        std::ofstream probe(profilePath / L".write-check", std::ios::trunc);
        if (!probe) throw std::runtime_error("The profile folder is not writable; login cannot be saved.");
        probe.close(); fs::remove(profilePath / L".write-check");
        readSessionCookies();
        engine.load(runtimePath / L"node.dll");
        engine.wkeInitialize();
        // These are global settings and must be applied BEFORE creating the first view.
        engine.wkeSetCookieJarFullPath(nullptr, (profilePath / L"cookies.dat").c_str());
        engine.wkeSetLocalStorageFullPath(nullptr, (profilePath / L"Storage").c_str());
        // Prefer the verified newer NPAPI runtime. The bundled 11.5 plugin
        // crashes in AVM2 JIT-generated code when loading current Wartune.
        pluginPath = profilePath.parent_path() / L"WartuneRuntime" / L"plugins";
        if (!fs::exists(pluginPath / L"NPSWF32_32_0_0_371.dll"))
            throw std::runtime_error("Flash 32 runtime is missing. Run windows-client/setup-flash.ps1 first; Flash 11.5 is incompatible with this game.");
        engine.wkeAddPluginDirectory(nullptr, pluginPath.c_str());
        engine.wkeSetNpapiPluginsEnabled(nullptr, true);
        engine.wkeSetDebugConfig(nullptr, "diskCachePath", utf8((profilePath / L"Cache").wstring()).c_str());
        engine.wkeSetDebugConfig(nullptr, "diskCacheLimitDisk", "268435456");
        if (streamWorker) engine.wkeSetDebugConfig(nullptr, "diskCache", "0");
        INITCOMMONCONTROLSEX controls{sizeof(INITCOMMONCONTROLSEX), ICC_STANDARD_CLASSES};
        InitCommonControlsEx(&controls);
        uiFont = CreateFontW(-15, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
        WNDCLASSW cls{};
        cls.lpfnWndProc = windowProc; cls.hInstance = instance; cls.lpszClassName = L"InvntyWartuneDesktop";
        cls.hCursor = LoadCursorW(nullptr, IDC_ARROW); cls.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
        cls.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_BTNFACE + 1);
        RegisterClassW(&cls);
        ULONG_PTR gdiplusToken = 0;
        if (streamWorker) {
            _setmode(_fileno(stdout), _O_BINARY);
            Gdiplus::GdiplusStartupInput gdiplusInput;
            Gdiplus::GdiplusStartup(&gdiplusToken, &gdiplusInput, nullptr);
        }
        Window* first = createWindow(streamTest ? "http://127.0.0.1:18763/write" : testMode.empty() ? gameUrl : "http://127.0.0.1:18763/" + utf8(testMode), true);
        if (streamWorker) {
            std::thread([handle = first->handle]() {
                std::string line;
                while (std::getline(std::cin, line)) {
                    if (line.size() > 8192) continue;
                    auto input = std::make_unique<std::string>(line);
                    if (PostMessageW(handle, WM_APP + 10, 0, reinterpret_cast<LPARAM>(input.get()))) input.release();
                }
                PostMessageW(handle, WM_CLOSE, 0, 0);
            }).detach();
        }
        MSG msg;
        while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
            if (msg.message == WM_KEYDOWN && (msg.wParam == VK_F11 || msg.wParam == VK_F5)) {
                HWND root = GetAncestor(msg.hwnd, GA_ROOT);
                auto w = reinterpret_cast<Window*>(GetWindowLongPtrW(root, GWLP_USERDATA));
                if (w) { if (msg.wParam == VK_F11) toggleFullscreen(w); else engine.wkeReload(w->view); continue; }
            }
            TranslateMessage(&msg); DispatchMessageW(&msg);
        }
        DeleteObject(uiFont);
        ReleaseMutex(mutex); CloseHandle(mutex);
        // MiniBlink's legacy runtime owns worker threads until process termination.
        return exitCode;
    } catch (const std::exception& error) {
        if (streamWorker) std::cerr << error.what() << std::endl;
        else MessageBoxW(nullptr, wide(error.what()).c_str(), L"Wartune Desktop — startup error", MB_OK | MB_ICONERROR);
        return 1;
    }
}
