import subprocess
import tempfile
import unittest
from pathlib import Path


class PageOrderTests(unittest.TestCase):
    def test_front_precedes_back_and_sheets_are_numeric(self):
        library = Path(__file__).with_name("lib.sh")
        with tempfile.TemporaryDirectory() as directory:
            names = ["page001_back.jpg", "page001_front.jpg", "page002_back.jpg",
                     "page002_front.jpg", "page010_back.jpg", "page010_front.jpg",
                     "page1000_front.jpg", "page1000_back.jpg"]
            for name in names:
                (Path(directory) / name).touch()
            result = subprocess.run(
                ["bash", "-c", 'source "$1"; drop_blank=0; load_pages "$2"; printf "%s\\n" "${pages[@]##*/}"',
                 "test", str(library), directory],
                check=True, text=True, capture_output=True,
            )
            self.assertEqual(result.stdout.splitlines(), [
                "page001_front.jpg", "page001_back.jpg", "page002_front.jpg", "page002_back.jpg",
                "page010_front.jpg", "page010_back.jpg", "page1000_front.jpg", "page1000_back.jpg",
            ])


if __name__ == "__main__":
    unittest.main()
