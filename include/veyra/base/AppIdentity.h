#pragma once
// Name and per-user identifiers of this private build. It runs next to other
// Veyra copies, so everything a Windows account shares between processes (pipe,
// Run entry, %LOCALAPPDATA% folder, loopback port, taskbar group) is its own.
// Left shared on purpose: "Local\Veyra.Capture.*" (one program per capture card)
// and the virtual camera's objects (one installed camera module per PC).
// CMakeLists.txt reads displayName and displayVersion for the version resources.

namespace veyra::identity {

inline constexpr char displayName[] = "GTA 6 Capture Card";
inline constexpr wchar_t displayNameW[] = L"GTA 6 Capture Card";
inline constexpr char displayVersion[] = "1.0";
inline constexpr wchar_t launcherFile[] = L"GTA 6 Capture Card.exe";

inline constexpr wchar_t appUserModelId[] = L"GTA6CaptureCard.Player";
inline constexpr wchar_t localDataFolder[] = L"GTA 6 Capture Card";   // under %LOCALAPPDATA%
inline constexpr wchar_t loginStartupValue[] = L"GTA 6 Capture Card"; // HKCU\...\Run
inline constexpr wchar_t loginStartupMutex[] = L"Local\\GTA6CaptureCard.LoginStartup";
inline constexpr wchar_t profileMutexPrefix[] = L"Local\\GTA6CaptureCard.Profile.";
inline constexpr char ipcPipeName[] = "gta6-capture-card-ipc";
inline constexpr unsigned short playbackPort = 18775;                 // upstream: 18765
inline constexpr char urlScheme[] = "gta6capture";                    // upstream: veyra

// An official Veyra release would replace this build.
inline constexpr bool updateCheckEnabled = false;

} // namespace veyra::identity
