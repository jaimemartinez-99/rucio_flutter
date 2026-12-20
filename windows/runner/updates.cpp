#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <filesystem>
#include <string>

namespace {
namespace fs = std::filesystem;
using Microsoft::WRL::ComPtr;

fs::path KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR value = nullptr;
  if (FAILED(SHGetKnownFolderPath(id, 0, nullptr, &value))) return {};
  fs::path path(value);
  CoTaskMemFree(value);
  return path;
}

bool UpdateShortcut(const std::string& folder) {
  if (folder.rfind("Rucio-", 0) != 0 ||
      folder.find_first_not_of(
          "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-") !=
          std::string::npos) {
    return false;
  }
  const auto desktop = KnownFolder(FOLDERID_Desktop);
  const auto local = KnownFolder(FOLDERID_LocalAppData);
  if (desktop.empty() || local.empty()) return false;
  const auto directory = local / L"Programs" / L"Rucio" / folder;
  const auto exe = directory / L"rucio_flutter.exe";
  if (!fs::is_regular_file(exe)) return false;
  wchar_t current[MAX_PATH];
  const DWORD length = GetModuleFileNameW(nullptr, current, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return false;

  fs::path destination;
  ComPtr<IShellLinkW> link;
  ComPtr<IPersistFile> file;
  for (const auto& entry : fs::directory_iterator(desktop)) {
    const auto& path = entry.path();
    if (_wcsicmp(path.extension().c_str(), L".lnk") != 0) continue;
    link.Reset();
    file.Reset();
    wchar_t target[MAX_PATH] = {};
    if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&link))) &&
        SUCCEEDED(link.As(&file)) &&
        SUCCEEDED(file->Load(path.c_str(), STGM_READ)) &&
        SUCCEEDED(link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH)) &&
        _wcsicmp(target, current) == 0) {
      destination = path;
      break;
    }
  }
  if (destination.empty()) {
    destination = desktop / L"Rucio.lnk";
    if (fs::exists(destination)) {
      destination = desktop / (fs::path(folder).wstring() + L".lnk");
      if (fs::exists(destination)) return false;
    }
    file.Reset();
    link.Reset();
    if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&link))) ||
        FAILED(link.As(&file))) {
      return false;
    }
  }
  return SUCCEEDED(link->SetPath(exe.c_str())) &&
         SUCCEEDED(link->SetWorkingDirectory(directory.c_str())) &&
         SUCCEEDED(link->SetIconLocation(exe.c_str(), 0)) &&
         SUCCEEDED(file->Save(destination.c_str(), TRUE));
}
}

void RegisterUpdateChannel(flutter::BinaryMessenger* messenger) {
  using Value = flutter::EncodableValue;
  flutter::MethodChannel<Value> channel(
      messenger, "com.rucio/updates", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [](const flutter::MethodCall<Value>& call,
         std::unique_ptr<flutter::MethodResult<Value>> result) {
        if (call.method_name() == "version") {
          result->Success(Value(FLUTTER_VERSION));
        } else if (call.method_name() == "shortcut") {
          const auto* folder = std::get_if<std::string>(call.arguments());
          try {
            if (folder && UpdateShortcut(*folder)) {
              result->Success();
              return;
            }
          } catch (const std::exception&) {
          }
          result->Error("shortcut", "No se pudo actualizar el acceso directo.");
        } else {
          result->NotImplemented();
        }
      });
}
