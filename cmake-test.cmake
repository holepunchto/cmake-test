include_guard()

set(TEST_TIMEOUT 30 CACHE STRING "Seconds before each test times out")

function(add_test_runner target)
  set(multi_value_keywords
    FEATURES
    LINK
    EXPORTS
  )

  cmake_parse_arguments(
    PARSE_ARGV 1 ARGV "" "" "${multi_value_keywords}"
  )

  # Tests link the shared library when there is one, so that its exports are
  # tested too, and the static library otherwise.
  list(TRANSFORM ARGV_LINK REPLACE "^(.+)::<TYPE>$" "$<IF:$<TARGET_EXISTS:\\1::shared>,\\1::shared,\\1::static>")

  add_executable(${target} ${ARGV_UNPARSED_ARGUMENTS})

  target_compile_features(
    ${target}
    PRIVATE
      ${ARGV_FEATURES}
  )

  # Tests check their results with assert(), which NDEBUG would compile out.
  if(MSVC)
    target_compile_options(${target} PRIVATE /UNDEBUG)
  else()
    target_compile_options(${target} PRIVATE -UNDEBUG)
  endif()

  target_link_libraries(
    ${target}
    PRIVATE
      ${ARGV_LINK}
  )

  # Exports let code that the test loads at runtime call back into it. A lone
  # EXPORTS exports every symbol of the test, and a list only those symbols.
  if(ARGV_EXPORTS)
    _export_test_symbols(${target} ${ARGV_EXPORTS})
  elseif("EXPORTS" IN_LIST ARGV_KEYWORDS_MISSING_VALUES)
    set_target_properties(
      ${target}
      PROPERTIES
      ENABLE_EXPORTS ON
      WINDOWS_EXPORT_ALL_SYMBOLS ON
    )
  endif()

  if(WIN32)
    get_directory_property(executables test_runtime_dll_executables)

    if(NOT executables)
      cmake_language(DEFER CALL copy_test_runtime_dlls)
    endif()

    set_property(DIRECTORY APPEND PROPERTY test_runtime_dll_executables ${target})
  endif()
endfunction()

function(add_test_executable target)
  set(one_value_keywords
    TIMEOUT
    WORKING_DIRECTORY
  )

  set(multi_value_keywords
    FEATURES
    LINK
    EXPORTS
    ARGS
    LABELS
    PROPERTIES
  )

  cmake_parse_arguments(
    PARSE_ARGV 1 ARGV "" "${one_value_keywords}" "${multi_value_keywords}"
  )

  if(NOT ARGV_TIMEOUT)
    set(ARGV_TIMEOUT ${TEST_TIMEOUT})
  endif()

  if(NOT ARGV_LABELS)
    set(ARGV_LABELS unit)
  endif()

  if(NOT ARGV_WORKING_DIRECTORY)
    set(ARGV_WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}")
  endif()

  set(exports)

  if(ARGV_EXPORTS OR "EXPORTS" IN_LIST ARGV_KEYWORDS_MISSING_VALUES)
    set(exports EXPORTS ${ARGV_EXPORTS})
  endif()

  add_test_runner(${target} ${ARGV_UNPARSED_ARGUMENTS} FEATURES ${ARGV_FEATURES} LINK ${ARGV_LINK} ${exports})

  add_test(
    NAME ${target}
    COMMAND ${target} ${ARGV_ARGS}
    WORKING_DIRECTORY "${ARGV_WORKING_DIRECTORY}"
  )

  set_tests_properties(
    ${target}
    PROPERTIES
      TIMEOUT ${ARGV_TIMEOUT}
      LABELS "${ARGV_LABELS}"
      ${ARGV_PROPERTIES}
  )
endfunction()

# Windows searches the system directories before PATH, so a DLL that shares its
# name with a system DLL must sit next to the executable to be found. The DLLs
# are copied once per directory, as concurrent copies of the same DLL from each
# test fail with a sharing violation.
function(copy_test_runtime_dlls)
  get_directory_property(executables test_runtime_dll_executables)

  set(dlls)

  foreach(executable IN LISTS executables)
    list(APPEND dlls "$<TARGET_RUNTIME_DLLS:${executable}>")
  endforeach()

  set(dlls "$<REMOVE_DUPLICATES:$<FILTER:${dlls},EXCLUDE,^$>>")

  list(GET executables 0 executable)

  cmake_path(RELATIVE_PATH CMAKE_CURRENT_BINARY_DIR BASE_DIRECTORY "${CMAKE_BINARY_DIR}" OUTPUT_VARIABLE target)

  string(MAKE_C_IDENTIFIER "test_runtime_dlls_${target}" target)

  add_custom_target(
    ${target}
    ALL
    COMMAND "$<IF:$<BOOL:${dlls}>,${CMAKE_COMMAND};-E;copy_if_different;${dlls};$<TARGET_FILE_DIR:${executable}>,${CMAKE_COMMAND};-E;true>"
    COMMAND_EXPAND_LISTS
    VERBATIM
  )

  add_dependencies(${target} ${executables})
endfunction()

function(add_test_executables)
  set(one_value_keywords
    PREFIX
    BASE_DIRECTORY
    TIMEOUT
    WORKING_DIRECTORY
  )

  set(multi_value_keywords
    DISABLED
    FEATURES
    LINK
    EXPORTS
    ARGS
    LABELS
    PROPERTIES
  )

  cmake_parse_arguments(
    PARSE_ARGV 0 ARGV "" "${one_value_keywords}" "${multi_value_keywords}"
  )

  _resolve_test_files(sources disabled)

  set(forwarded_arguments)

  foreach(keyword IN LISTS one_value_keywords multi_value_keywords)
    if(keyword MATCHES "^(PREFIX|BASE_DIRECTORY|DISABLED|PROPERTIES)$" OR NOT DEFINED ARGV_${keyword})
      continue()
    endif()

    list(APPEND forwarded_arguments ${keyword} ${ARGV_${keyword}})
  endforeach()

  if("EXPORTS" IN_LIST ARGV_KEYWORDS_MISSING_VALUES)
    list(APPEND forwarded_arguments EXPORTS)
  endif()

  foreach(source IN LISTS sources)
    cmake_path(RELATIVE_PATH source BASE_DIRECTORY "${ARGV_BASE_DIRECTORY}" OUTPUT_VARIABLE target)

    cmake_path(REMOVE_EXTENSION target LAST_ONLY)

    string(REGEX REPLACE "[^A-Za-z0-9_.+-]" "_" target "${ARGV_PREFIX}${target}")

    set(properties ${ARGV_PROPERTIES})

    if(source IN_LIST disabled)
      list(APPEND properties DISABLED ON)
    endif()

    add_test_executable(${target} "${source}" ${forwarded_arguments} PROPERTIES ${properties})
  endforeach()
endfunction()

function(add_test_script name file)
  set(option_keywords
    OPTIONAL
  )

  set(one_value_keywords
    TIMEOUT
    WORKING_DIRECTORY
  )

  set(multi_value_keywords
    RUNNER
    ARGS
    LABELS
    PROPERTIES
  )

  cmake_parse_arguments(
    PARSE_ARGV 2 ARGV "${option_keywords}" "${one_value_keywords}" "${multi_value_keywords}"
  )

  if(ARGV_OPTIONAL)
    _test_runner_exists("${ARGV_RUNNER}" exists)

    if(NOT exists)
      return()
    endif()
  endif()

  if(NOT ARGV_RUNNER)
    message(FATAL_ERROR "RUNNER is required")
  endif()

  if(NOT ARGV_TIMEOUT)
    set(ARGV_TIMEOUT ${TEST_TIMEOUT})
  endif()

  if(NOT ARGV_LABELS)
    set(ARGV_LABELS unit)
  endif()

  if(NOT ARGV_WORKING_DIRECTORY)
    set(ARGV_WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}")
  endif()

  cmake_path(ABSOLUTE_PATH file NORMALIZE)

  add_test(
    NAME ${name}
    COMMAND ${ARGV_RUNNER} "${file}" ${ARGV_ARGS}
    WORKING_DIRECTORY "${ARGV_WORKING_DIRECTORY}"
  )

  set_tests_properties(
    ${name}
    PROPERTIES
      TIMEOUT ${ARGV_TIMEOUT}
      LABELS "${ARGV_LABELS}"
      ${ARGV_PROPERTIES}
  )
endfunction()

function(add_test_scripts)
  set(option_keywords
    OPTIONAL
  )

  set(one_value_keywords
    PREFIX
    BASE_DIRECTORY
    TIMEOUT
    WORKING_DIRECTORY
  )

  set(multi_value_keywords
    DISABLED
    RUNNER
    ARGS
    LABELS
    PROPERTIES
  )

  cmake_parse_arguments(
    PARSE_ARGV 0 ARGV "${option_keywords}" "${one_value_keywords}" "${multi_value_keywords}"
  )

  _resolve_test_files(files disabled)

  set(forwarded_arguments)

  foreach(keyword IN LISTS one_value_keywords multi_value_keywords)
    if(keyword MATCHES "^(PREFIX|BASE_DIRECTORY|DISABLED|PROPERTIES)$" OR NOT DEFINED ARGV_${keyword})
      continue()
    endif()

    list(APPEND forwarded_arguments ${keyword} ${ARGV_${keyword}})
  endforeach()

  if(ARGV_OPTIONAL)
    _test_runner_exists("${ARGV_RUNNER}" exists)

    if(NOT exists)
      return()
    endif()
  endif()

  foreach(file IN LISTS files)
    cmake_path(RELATIVE_PATH file BASE_DIRECTORY "${ARGV_BASE_DIRECTORY}" OUTPUT_VARIABLE name)

    set(properties ${ARGV_PROPERTIES})

    if(file IN_LIST disabled)
      list(APPEND properties DISABLED ON)
    endif()

    add_test_script("${ARGV_PREFIX}${name}" "${file}" ${forwarded_arguments} PROPERTIES ${properties})
  endforeach()
endfunction()

# Exports only the given symbols from a test executable.
function(_export_test_symbols target)
  set(symbols ${ARGN})

  set(file "${CMAKE_CURRENT_BINARY_DIR}/${target}")

  set_target_properties(
    ${target}
    PROPERTIES
    ENABLE_EXPORTS ON
  )

  if(WIN32)
    set(file "${file}.def")

    list(JOIN symbols "\n  " symbols)

    file(CONFIGURE OUTPUT "${file}" CONTENT "EXPORTS\n  ${symbols}\n" @ONLY)

    target_sources(
      ${target}
      PRIVATE
        "${file}"
    )
  elseif(APPLE)
    set(file "${file}.exp")

    list(TRANSFORM symbols PREPEND "_")
    list(JOIN symbols "\n" symbols)

    file(CONFIGURE OUTPUT "${file}" CONTENT "${symbols}\n" @ONLY)

    target_link_options(
      ${target}
      PRIVATE
        "-Wl,-exported_symbols_list,${file}"
    )
  else()
    set(file "${file}.dynamic")

    list(JOIN symbols ";\n  " symbols)

    file(CONFIGURE OUTPUT "${file}" CONTENT "{\n  ${symbols};\n};\n" @ONLY)

    # Only the dynamic list decides what's exported, rather than every symbol as
    # ENABLE_EXPORTS would otherwise export.
    set_target_properties(
      ${target}
      PROPERTIES
      ENABLE_EXPORTS OFF
    )

    target_link_options(
      ${target}
      PRIVATE
        "-Wl,--dynamic-list=${file}"
    )
  endif()

  set_target_properties(
    ${target}
    PROPERTIES
    LINK_DEPENDS "${file}"
  )
endfunction()

# Checks whether the command of a runner is a target, a file, or a program on
# the PATH.
function(_test_runner_exists runner result)
  list(GET runner 0 command)

  set(exists OFF)

  if(TARGET ${command})
    set(exists ON)
  else()
    cmake_path(ABSOLUTE_PATH command NORMALIZE OUTPUT_VARIABLE path)

    if(EXISTS "${path}" AND NOT IS_DIRECTORY "${path}")
      set(exists ON)
    else()
      find_program(program NAMES ${command} NO_CACHE)

      if(program)
        set(exists ON)
      endif()
    endif()
  endif()

  set(${result} ${exists} PARENT_SCOPE)
endfunction()

# Resolves the unparsed test files and the DISABLED files of the calling
# function against its BASE_DIRECTORY, and checks that every disabled file is
# one of the tests.
macro(_resolve_test_files files_result disabled_result)
  if(NOT ARGV_BASE_DIRECTORY)
    set(ARGV_BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
  endif()

  cmake_path(ABSOLUTE_PATH ARGV_BASE_DIRECTORY NORMALIZE)

  set(${files_result})
  set(${disabled_result})

  foreach(_file IN LISTS ARGV_UNPARSED_ARGUMENTS)
    cmake_path(ABSOLUTE_PATH _file BASE_DIRECTORY "${ARGV_BASE_DIRECTORY}" NORMALIZE)

    list(APPEND ${files_result} "${_file}")
  endforeach()

  foreach(_file IN LISTS ARGV_DISABLED)
    cmake_path(ABSOLUTE_PATH _file BASE_DIRECTORY "${ARGV_BASE_DIRECTORY}" NORMALIZE)

    if(NOT _file IN_LIST ${files_result})
      message(FATAL_ERROR "${_file} is disabled, but isn't a test")
    endif()

    list(APPEND ${disabled_result} "${_file}")
  endforeach()
endmacro()

# A macro, as enable_testing() records its state in a variable of the calling
# scope that a function would discard.
macro(add_test_subdirectory)
  if(PROJECT_IS_TOP_LEVEL)
    enable_testing()

    add_subdirectory(${ARGV})
  endif()
endmacro()
