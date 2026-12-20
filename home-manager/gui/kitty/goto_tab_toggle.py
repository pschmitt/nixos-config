"""Kitten: go to tab N, or back to the previously active tab if already on N.

Usage in kitty.conf: map ctrl+1 kitten goto_tab_toggle.py 1
"""

from typing import List

from kitty.boss import Boss
from kittens.tui.handler import result_handler


def main(args: List[str]) -> str:
    pass


@result_handler(no_ui=True)
def handle_result(
    args: List[str], answer: str, target_window_id: int, boss: Boss
) -> None:
    tm = boss.active_tab_manager
    if tm is None:
        return
    n = int(args[1])
    if tm.active_tab_idx == n - 1:
        # 0 means "the last used tab"
        boss.goto_tab(0)
    else:
        boss.goto_tab(n)
