"""Starts moto with the corrections of this folder: python server.py -H 127.0.0.1 -p 5000"""
import os, sys
from importlib import import_module
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
os.environ.setdefault("MOTO_ACCOUNT_ID", "111122223333")

import moto.server
from moto.core.config import default_user_config

from layer import Layer

for f in sorted((HERE / "corrections").glob("*.py")):
    import_module(f"corrections.{f.stem}")
default_user_config.setdefault("stepfunctions", {})["execute_state_machine"] = True  # carries out the steps of a workflow
dispatcher = moto.server.DomainDispatcherApplication
moto.server.DomainDispatcherApplication = lambda *a: Layer(dispatcher(*a))
moto.server.main()
