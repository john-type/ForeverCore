option(BUILD_WOW_EDITOR "Build the WoW Editor module" OFF)
if(NOT BUILD_WOW_EDITOR)
  return()
endif()

add_library(wow-editor STATIC
  WoWEditorArmor.cpp
  WoWEditorArmor.h
  WoWEditorCatalog.cpp
  WoWEditorCatalog.h
  WoWEditorInspector.cpp
  WoWEditorInspector.h
  WoWEditorInspectorCombat.cpp
  WoWEditorInspectorSpawn.cpp
  WoWEditorItemProbe.cpp
  WoWEditorItemCatalog.cpp
  WoWEditorItemCatalog.h
  WoWEditorItemDraft.cpp
  WoWEditorItemMaker.cpp
  WoWEditorItemMaker.h
  WoWEditorItemNative.cpp
  WoWEditorItemNative.h
  WoWEditorNameProbe.cpp
  WoWEditorPersistence.cpp
  WoWEditorPersistence.h
  WoWEditorPlacement.cpp
  WoWEditorPlacement.h
  WoWEditorProtocol.cpp
  WoWEditorProtocol.h
  WoWEditorScripts.cpp
  WoWEditorStats.h)

target_link_libraries(wow-editor
  PRIVATE
    trinity-core-interface
  PUBLIC
    game-interface)

trinity_add_module(wow-editor AddSC_wow_editor
  CONFIGS
    ${CMAKE_CURRENT_SOURCE_DIR}/conf/woweditor.conf.dist)
