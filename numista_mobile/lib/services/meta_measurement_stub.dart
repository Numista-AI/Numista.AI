final Map<String, String> _memorySessionStorage = <String, String>{};

String? readSessionStorageItem(String key) => _memorySessionStorage[key];

void writeSessionStorageItem(String key, String value) {
  _memorySessionStorage[key] = value;
}

void removeSessionStorageItem(String key) {
  _memorySessionStorage.remove(key);
}

bool isPlatformGpcActive() => false;

void navigateToExternalUrl(String url) {
  // No-op on non-web platforms.
}
