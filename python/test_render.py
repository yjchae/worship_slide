"""render 명령 self-check: python3 python/test_render.py [파일]

인자를 주지 않으면 tmp_sample/에서 첫 pptx를 집는다.
LibreOffice가 없으면 skip.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from pptx import Presentation

import ppt_tool
from ppt_tool import get_libreoffice_executable, render_presentation_images


def pick_sample():
    if len(sys.argv) > 1:
        return Path(sys.argv[1])
    sample_dir = Path(__file__).resolve().parent.parent / "tmp_sample"
    candidates = sorted(sample_dir.rglob("*.pptx"))
    return candidates[0] if candidates else None


def check_powerpoint_fails_without_libreoffice():
    """PowerPoint 가 못 구웠는데 LibreOffice 도 없으면 traceback 이 아니라 설치 안내용 오류."""
    with tempfile.TemporaryDirectory() as tmp:
        sample = Path(tmp) / "a.pptx"
        Presentation().save(str(sample))
        with (
            mock.patch.object(ppt_tool, "get_app_support_root", return_value=Path(tmp) / "cache"),
            mock.patch.object(ppt_tool, "get_libreoffice_executable", return_value=None),
            mock.patch.object(ppt_tool, "powerpoint_available", return_value=True),
            mock.patch.object(ppt_tool, "_convert_with_powerpoint", side_effect=RuntimeError("실패")),
        ):
            assert render_presentation_images(sample) == {"error": "libreoffice_missing"}


def check_applescript_timeout_is_remembered():
    """스크립트 안에서 시간이 넘어도(-1712, 보통 오류로 끝난다) 표시를 남겨 두 번째 굽기가 또 기다리지 않는다."""
    for stderr, remembered in (("execution error: AppleEvent timed out. (-1712)", True), ("다른 오류 (-1728)", False)):
        with tempfile.TemporaryDirectory() as tmp:
            sample = Path(tmp) / "a.pptx"
            Presentation().save(str(sample))
            done = subprocess.CompletedProcess([], 1, "", stderr)
            with (
                mock.patch.object(sys, "platform", "darwin"),
                mock.patch.object(ppt_tool, "get_cache_root", return_value=Path(tmp) / "cache" / "x"),
                mock.patch.object(ppt_tool, "_powerpoint_work_dir", return_value=Path(tmp) / "work"),
                mock.patch.object(ppt_tool, "_run_child", return_value=done) as run,
            ):
                try:
                    ppt_tool._convert_with_powerpoint(sample, Path(tmp))
                    raise AssertionError("실패해야 한다")
                except RuntimeError as error:
                    assert ("시간 초과" in str(error)) == remembered, error
                assert ppt_tool._powerpoint_timeout_marker().exists() == remembered
                assert "TIMEOUT__" not in run.call_args.kwargs["input"]


def check_layout_order():
    """편집 페이지 배경: macOS 는 LibreOffice 먼저(실패·없음이면 PowerPoint), Windows 는 PowerPoint 먼저."""
    def order(platform, libreoffice="soffice", fails=()):
        calls = []

        def engine(name):
            def run(*_):
                calls.append(name)
                if name in fails:
                    raise RuntimeError(name)
                return name
            return run

        with (
            mock.patch.object(sys, "platform", platform),
            mock.patch.object(ppt_tool, "get_libreoffice_executable", return_value=libreoffice),
            mock.patch.object(ppt_tool, "powerpoint_available", return_value=True),
            mock.patch.object(ppt_tool, "has_restricted_embedded_fonts", return_value=False),
            mock.patch.object(ppt_tool, "_convert_with_powerpoint", side_effect=engine("pp")),
            mock.patch.object(ppt_tool, "_convert_with_libreoffice", side_effect=engine("lo")),
        ):
            ppt_tool._convert_to_pdf_for_layout(Path("a.pptx"), Path("out"))
        return calls

    assert order("darwin") == ["lo"]
    assert order("darwin", fails=["lo"]) == ["lo", "pp"]
    assert order("darwin", libreoffice=None) == ["pp"]
    assert order("win32") == ["pp"]
    assert order("win32", fails=["pp"]) == ["pp", "lo"]


def check_windows_fonts():
    """Windows: 변환하는 동안만 심은 글꼴을 등록한다. 남의 글꼴은 안 건드리고, 전에 죽어 남은 우리 것은 치운다."""
    prefix = ppt_tool._WINDOWS_FONT_PREFIX
    mine = {"맑은 고딕 (TrueType)": "malgun.ttf"}
    registry = {**mine, prefix + "old (TrueType)": "old.ttf"}
    loaded = ["old.ttf"]
    winreg = mock.MagicMock(REG_SZ=1)
    winreg.QueryInfoKey.side_effect = lambda _: (0, len(registry), 0)
    winreg.EnumValue.side_effect = lambda _, i: (*list(registry.items())[i], 1)
    winreg.SetValueEx.side_effect = lambda _, name, *rest: registry.__setitem__(name, rest[-1])
    winreg.DeleteValue.side_effect = lambda _, name: registry.pop(name)
    gdi32 = SimpleNamespace(AddFontResourceW=loaded.append, RemoveFontResourceW=loaded.remove)
    windll = SimpleNamespace(gdi32=gdi32, user32=mock.MagicMock())
    import ctypes

    with mock.patch.dict(sys.modules, winreg=winreg), mock.patch.object(ctypes, "windll", windll, create=True):
        try:
            with ppt_tool._temporary_windows_fonts(["a.ttf", "b.ttf"]):
                assert loaded == ["a.ttf", "b.ttf"] and len(registry) == 3, (loaded, registry)
                raise ValueError("변환 실패")
        except ValueError:
            pass
        assert registry == mine and loaded == [], (registry, loaded)
        winreg.CreateKey.side_effect = OSError("막힘")  # 등록을 못 해도 변환은 한다
        with ppt_tool._temporary_windows_fonts(["a.ttf"]):
            pass


def main():
    check_applescript_timeout_is_remembered()
    check_layout_order()
    check_windows_fonts()
    check_powerpoint_fails_without_libreoffice()

    if get_libreoffice_executable() is None:
        print("skip: LibreOffice 없음")
        return

    sample = pick_sample()
    if sample is None:
        print("skip: 샘플 pptx 없음")
        return

    expected = len(Presentation(str(sample)).slides)
    result = render_presentation_images(sample)

    assert "error" not in result, result
    assert result["page_count"] == expected, (result["page_count"], expected)
    assert len(result["image_paths"]) == expected
    for path in result["image_paths"]:
        assert os.path.getsize(path) > 0, path

    # 두 번째 호출은 캐시에서 같은 결과가 나와야 한다.
    assert render_presentation_images(sample)["image_paths"] == result["image_paths"]

    print(f"ok: {sample.name} → {expected}장")


if __name__ == "__main__":
    main()
