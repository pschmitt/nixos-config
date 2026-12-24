{ final, prev }:
let
  # Scope these dependency updates to changedetection.io.
  bump =
    version: hash: package:
    package.overridePythonAttrs (old: {
      inherit version;
      src = final.fetchPypi {
        inherit (old) pname;
        inherit version hash;
      };
    });
  python3Packages = final.python3Packages.overrideScope (
    _pyFinal: pyPrev: {
      chardet =
        (bump "7.7.0" "sha256-C6OKBSAbCr91cMEtivRcMLKvg1vVzFK/xxBQgu2oLB4=" pyPrev.chardet)
        .overridePythonAttrs
          (old: {
            # These tests clone a separate corpus over the network. The offline
            # unit suite and import check still run.
            disabledTestPaths = (old.disabledTestPaths or [ ]) ++ [ "tests/test_accuracy.py" ];
            disabledTests = (old.disabledTests or [ ]) ++ [
              "test_none_none_files_have_correct_mime_types"
              "test_demote_niche_latin_stands_down_on_sparse_evidence"
              "test_all_test_data_pairs_have_models"
            ];
          });
      # HTTPX uses chardet only in its test suite. Keep that suite on the
      # pinned dependency to preserve its encoding fixtures.
      httpx = pyPrev.httpx.override { inherit (final.python3Packages) chardet; };
      inscriptis = bump "2.7.7" "sha256-2Y1qLgbbwh8Iemk476WftXRkg8Dk7iF0qTk2Yzxfqy0=" pyPrev.inscriptis;
      regex = bump "2026.11.15" "sha256-1ux+KeYuv5OrKlk9ETcCK2AlSX2GEOXLZm1S+e5bsM4=" pyPrev.regex;
      wtforms = bump "3.3.0" "sha256-77xiawto07y3eCLg7OuZX1bF6dCutCILncL8nwPn4e0=" pyPrev.wtforms;
    }
  );
in
{
  # Keep the native package at the deployed container's version for the cutover.
  # Local version bump. Remove when Nixpkgs ships 0.71.2 or newer and its dependencies.
  # Reviewed 2026-12-24 against nixpkgs
  # 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6, which still ships 0.70.4.
  changedetection-io =
    (prev.changedetection-io.override { inherit python3Packages; }).overridePythonAttrs
      (old: {
        version = "0.71.2";
        src = final.fetchFromGitHub {
          owner = "dgtlmoon";
          repo = "changedetection.io";
          tag = "0.71.2";
          hash = "sha256-HLRYEUkiE/yhiRqrMo0Xe4qV125iAUs5Fva9gye/IN8=";
        };
        # 0.71 added the XLSX import and skin files.
        dependencies = old.dependencies ++ [
          python3Packages.defusedxml
          python3Packages.pyyaml
        ];
      });
}
