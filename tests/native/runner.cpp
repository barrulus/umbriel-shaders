// SPDX-License-Identifier: MIT
#include "scripting/luau_host.h"
#include "scripting/plugin_bindings.h"
#include "scripting/script_api_context.h"
#include "scripting/ui_prelude.h"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <time.h>

static std::string read(const std::filesystem::path& path) {
  std::ifstream file(path);
  if (!file) throw std::runtime_error("cannot read " + path.string());
  return {std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
}

static double cpuMs() {
  timespec time;
  clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time);
  return time.tv_sec * 1000.0 + time.tv_nsec / 1e6;
}

int main(int argc, char** argv) {
  if (argc < 3) return 1;
  const std::filesystem::path root(argv[1]);
  setenv("CATALOGUE_TEST_FILE", argv[2], 1);
  for (const std::string scenario : {"worker", "cold", "warm", "stale", "corrupt", "retry", "network", "closed", "paused", "browse"}) {
    if (argc > 3 && scenario != "worker") continue;
    scripting::ScriptApiContext api;
    LuauHost host(api, "barrulus/umbriel-shaders:test");
    host.setPluginDir(root / "umbriel-shaders");
    host.loadTranslations();
    scripting::PluginBindingContext context;
    context.ownerId = "barrulus/umbriel-shaders:test";
    context.host = &host;
    host.setScriptContext(&context);
    auto call = [&](const char* name, int budget = 25) {
      if (!host.callGlobalWithBudget(name, std::chrono::milliseconds(budget)))
        throw std::runtime_error(scenario + ": " + host.lastError());
    };
    if (!host.exec("=ui", scripting::kUiPrelude)
        || !host.exec("=catalogue-test", read(root / "tests/native/catalogue.luau"))) return 2;
    call("prepare", 2000);
    const char* tick;
    if (scenario == "worker") {
      call("decoderTests", 2000);
      call("begin");
      tick = "step";
    } else {
      const scripting::ScriptArgs args{scenario};
      if (!host.callGlobalWithArgsAndBudget("startPanelScenario", args, std::chrono::milliseconds(25))) return 3;
      if (!host.exec("=panel", "local noctalia = testNoctalia\nlocal panel = testPanel\n" + read(root / "umbriel-shaders/panel.luau"))) return 4;
      call("panelOpenTest");
      tick = "panelStep";
    }
    int frames = 0;
    double maximum = 0, total = 0;
    while (host.hasGlobal(tick)) {
      if (++frames > 10000) throw std::runtime_error("job did not complete");
      const auto start = cpuMs();
      call(tick);
      const auto elapsed = cpuMs() - start;
      maximum = std::max(maximum, elapsed);
      total += elapsed;
    }
    if (scenario == "worker") call("verify", 2000);
    std::cout << "PASS " << scenario << " frames=" << frames << " max_cpu_ms=" << maximum
              << " total_cpu_ms=" << total << std::endl;
  }
}
