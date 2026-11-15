{
  description = "GNU make as a single self-contained binary";

  nixConfig = {
    extra-substituters = [ "https://unpins.cachix.org" ];
    extra-trusted-public-keys = [ "unpins.cachix.org-1:DDaShjbZ8VvcqxeTcAU3kV9vxZQBlyb7V/uLBHfTynI=" ];
  };

  inputs.unpins-lib.url = "github:unpins/nix-lib";

  # nixpkgs ships GNU make as `gnumake` (the binary is `make`); native build
  # bridges the name mismatch here so the consumer-facing repo stays at
  # `unpins/make`. `pkgsAttr = "gnumake"` points the Windows man graft at the
  # right nixpkgs attr — without it the graft looks up a nonexistent `make`
  # attr, resolves to null, and make.exe ships no embedded man.
  outputs = { self, unpins-lib }:
    unpins-lib.lib.mkStandaloneFlake {
      inherit self;
      name = "make";
      smoke = [ "--version" ];
      smokePattern = "^GNU Make [0-9]+\\.[0-9]+";
      pkgsAttr = "gnumake";

      # Build via the unpin-llvm engine + emit a bitcode multicall module.
      engine = "unpin-llvm";
      multicall = {
        # The `.exe` on the engine too, not the nixpkgs mingw-gcc cross.
        windows = true;
        programs = [{ name = "make"; }];
        # Configured with prefix=$out, make bakes that prefix's `include` and
        # `lib` into its default `.INCLUDE_DIRS` and library search path. Both
        # are dead in the shipped binary (the base installs neither, and the
        # directory does not exist on a user's machine); the standard
        # /usr/include, /usr/local/include entries are unaffected. Nix still
        # counts them as runtime refs and drags the base build behind them.
        removeReferences = [ "gnumake-static" "gnumake-x86_64-w64-mingw32" ];
      };

      # Upstream's Perl suite, minus six scripts: features/load and
      # features/loadapi need dlopen, which a static binary lacks; the other
      # four expect the default SHELL to be /bin/sh, which nixpkgs' purity
      # patch makes `sh` from PATH (and some of them empty PATH).
      build = pkgs: pkgs.pkgsStatic.gnumake.overrideAttrs (old: {
        doCheck = pkgs.stdenv.buildPlatform.canExecute pkgs.stdenv.hostPlatform;
        nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [ pkgs.buildPackages.perl ];
        preCheck = ''
          tests=$(cd tests/scripts && find . -mindepth 2 -type f | sed 's|^\./||' | sort \
            | grep -vxE 'features/load|features/loadapi|features/targetvars|functions/shell|misc/general4|variables/SHELL')
          checkFlagsArray+=("MAKETESTFLAGS=$(echo $tests)")
        '';
      });
      # Mingw quirk: src/job.c:378 calls `O (fatal, NILF, error_string)` (a
      # fatal-error macro whose argument is a *runtime* string), which trips
      # -Werror=format-security under mingw cross. Demoting it to a warning
      # lets the build finish — the call site only fires inside Windows-
      # specific batch-file creation, and `error_string` is the output of
      # `map_windows32_error_to_string`, not attacker-controlled input.
      windowsBuild = pkgs:
        let cross = unpins-lib.lib.mingwStaticCross pkgs; in
        cross.gnumake.overrideAttrs (old: {
          env = (old.env or { }) // {
            NIX_CFLAGS_COMPILE = builtins.concatStringsSep " " (
              (pkgs.lib.optional (old ? env && old.env ? NIX_CFLAGS_COMPILE)
                old.env.NIX_CFLAGS_COMPILE)
              ++ [ "-Wno-error=format-security" ]);
          };
        });
    };
}
