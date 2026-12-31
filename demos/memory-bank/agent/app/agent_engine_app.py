"""Standard AdkApp entrypoint for sgb7000 Memory Bank demo on Agent Runtime."""

from __future__ import annotations

from agentplatform.frameworks.adk import AdkApp

from app.agent import app as adk_definition
from app.app_utils import services

adk_app = AdkApp(
    app=adk_definition,
    memory_service_builder=services.get_memory_service,
)
