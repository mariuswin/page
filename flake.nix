{
  description = "page: a small web browser in Guile (G-Golf, GTK 4, WebKitGTK 6.0)";

  # Development and tests on NixOS only. The real package is the Guix one in
  # the machine repository (my/packages.scm).

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in {
      packages = forAll (pkgs: {
        # nixpkgs has no G-Golf; built from the GNU release as Guix does,
        # with the libraries it dlopens pointed at the store.
        g-golf = pkgs.stdenv.mkDerivation rec {
          pname = "g-golf";
          version = "0.8.7";
          src = pkgs.fetchurl {
            url = "mirror://gnu/g-golf/g-golf-${version}.tar.gz";
            hash = "sha256-shv8mSLGQdclu4KZoACiOo41U3sc7kN+dKQF3HZJNII=";
          };
          nativeBuildInputs = with pkgs; [ pkg-config guile texinfo ];
          buildInputs = with pkgs; [ guile guile-lib glib gobject-introspection libffi ];
          postPatch = ''
            substituteInPlace g-golf/init.scm \
              --replace-fail '"libgirepository-1.0"' '"${pkgs.gobject-introspection}/lib/libgirepository-1.0"' \
              --replace-fail '"libglib-2.0"' '"${pkgs.glib.out}/lib/libglib-2.0"' \
              --replace-fail '"libgobject-2.0"' '"${pkgs.glib.out}/lib/libgobject-2.0"' \
              --replace-fail '"libg-golf"' "\"$out/lib/libg-golf\""
          '';
          # init.scm now names the installed libg-golf, which the Scheme
          # compilation step loads: install that library first.
          preBuild = "make -C libg-golf install";
          doCheck = false;
          enableParallelBuilding = true;
        };
      });

      devShells = forAll (pkgs:
        let g-golf = self.packages.${pkgs.system}.g-golf;
        in {
          default = pkgs.mkShell {
            packages = with pkgs; [
              guile
              guile-lib
              g-golf
              gtk4
              webkitgtk_6_0
              glib
              gobject-introspection
              glib-networking
              gsettings-desktop-schemas
              # Headless Wayland compositor for the window smoke test.
              weston
              # Checks page.desktop.
              desktop-file-utils
            ];
            shellHook = ''
              export GUILE_LOAD_PATH="$PWD:${g-golf}/share/g-golf:${pkgs.guile-lib}/share/guile/site/3.0''${GUILE_LOAD_PATH:+:$GUILE_LOAD_PATH}"
              export GUILE_LOAD_COMPILED_PATH="${g-golf}/lib/g-golf/guile/3.0/site-ccache:${pkgs.guile-lib}/lib/guile/3.0/site-ccache''${GUILE_LOAD_COMPILED_PATH:+:$GUILE_LOAD_COMPILED_PATH}"
              export GI_TYPELIB_PATH="${pkgs.lib.makeSearchPath "lib/girepository-1.0" [ pkgs.gtk4 pkgs.webkitgtk_6_0 pkgs.glib.out pkgs.gobject-introspection pkgs.pango.out pkgs.gdk-pixbuf pkgs.harfbuzz pkgs.graphene pkgs.libsoup_3 pkgs.cairo ]}"
              export GIO_EXTRA_MODULES="${pkgs.glib-networking}/lib/gio/modules"
              export XDG_DATA_DIRS="${pkgs.gtk4}/share/gsettings-schemas/${pkgs.gtk4.name}:${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
            '';
          };
        });
    };
}
