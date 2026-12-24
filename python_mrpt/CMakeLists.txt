# ROS wrapper CMake project for these MRPT libraries:
# mrpt-nav, mrpt-kinematics

cmake_minimum_required(VERSION 3.5)
project(python_mrpt)

include(ExternalProject)

#----
# Extract version from package.xml
# Example line:" <version>0.3.2</version>"
file(READ package.xml contentPackageXML)
string(REGEX MATCH "<version>([0-9\.]*)</version>" _ ${contentPackageXML})
set(MRPT_VERSION_TO_DOWNLOAD ${CMAKE_MATCH_1})
message(STATUS "MRPT_VERSION_TO_DOWNLOAD: ${MRPT_VERSION_TO_DOWNLOAD} (detected in package.xml)")
#----

# Reduce chances of RAM exaustion:
set(PYMRPT_MAXIMUM_PARALLELIZATION 2)

ExternalProject_Add(
  mrpt
  PREFIX ${CMAKE_BINARY_DIR}/mrpt-build
  GIT_REPOSITORY https://github.com/MRPT/mrpt.git
  GIT_TAG ${MRPT_VERSION_TO_DOWNLOAD}
  # macOS/libc++: MRPT's checked-in binder pybind11 bindings spell std::vector/std::map
  # iterators with libstdc++-only names (__gnu_cxx::__normal_iterator / _Rb_tree_iterator)
  # inside dead cl.def() lines that libc++ cannot parse. Drop those lines (see
  # python_mrpt/ci_patch_pymrpt.sh for the full rationale). Idempotent; runs after the
  # source is fetched/updated, before configure.
  PATCH_COMMAND bash ${CMAKE_CURRENT_LIST_DIR}/ci_patch_pymrpt.sh <SOURCE_DIR>
  CMAKE_ARGS
    # MRPT 2.15.3's own first line is cmake_minimum_required(VERSION 3.1), and CMake 4 refuses
    # anything below 3.5. The flag colcon puts on OUR command line does not reach this nested
    # configure -- an ExternalProject only sees what CMAKE_ARGS passes it -- so the build died at
    # "Compatibility with CMake < 3.5 has been removed" before reaching any of MRPT's own code.
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    # An ExternalProject inherits nothing: this nested configure ran without the toolchain file and
    # without any prefix path, so MRPT's find_package(JPEG) found nothing and fell through to
    # building its own EP_JPEG -- whose first line is a pre-3.5 cmake_minimum_required, which CMake
    # 4 then refused. cmakemodules/script_jpeg.cmake prefers system JPEG on APPLE, so handing the
    # toolchain through is enough to take that branch instead of the bundled one.
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # The toolchain alone was not enough: it blocks /usr/local but never adds a prefix path, which
    # the workspace normally gets from the sourced ROS setup -- something an ExternalProject does
    # not see. Without it MRPT's find_package(JPEG) found nothing and built its own EP_JPEG.
    -DCMAKE_PREFIX_PATH=/opt/homebrew
    -DJPEG_ROOT=/opt/homebrew/opt/jpeg-turbo
    # Main settings:
    -DCMAKE_INSTALL_PREFIX=${CMAKE_INSTALL_PREFIX}
    -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
    # Disabled stuff:
    -DDISABLE_JSONCPP=ON
    -DMRPT_INSTALL_EXAMPLES=OFF
    -DMRPT_INSTALL_SHARE_DIRS=OFF
    -DMRPT_BUILD_MANPAGES=OFF
    -DMRPT_INSTALL_CONFIG_HEADERS=OFF
    -DDISABLE_ROS=ON # save cmake configure time
    # Granular builds for each ROS package:
    -DMRPT_BUILD_APPLICATIONS=OFF
    -DMRPT_DISABLE_PYTHON_BINDINGS=OFF   # Build pymrpt!
    -DMRPT_WITH_ROBOPEAK_LIDAR=OFF
    -DMRPT_BUILD_wxThings=OFF
    -DMRPT_BUILD_rplidar_sdk=OFF
    -DMRPT_BUILD_xsens=OFF
    # MRPT 2.15.3 defines MRPT_WITH_NANOGUI, not MRPT_BUILD_nanogui (see cmakemodules/
    # script_nanogui.cmake). CMake reported the old spelling under "Manually-specified variables
    # were not used by the project", so nanogui was never actually being disabled.
    -DMRPT_WITH_NANOGUI=OFF
    # Specific for pymrpt to prevent memory exhaustion:
    -DMRPT_PYTHON_LTO_PARALLEL_JOBS=${PYMRPT_MAXIMUM_PARALLELIZATION}  # Minimize RAM usage, at the cost of longer build time
    -DCMAKE_BUILD_PARALLEL_LEVEL=${PYMRPT_MAXIMUM_PARALLELIZATION}
    # Libs:
    -DBUILD_mrpt-apps=OFF
    -DBUILD_mrpt-bayes=OFF
    -DBUILD_mrpt-comms=OFF
    -DBUILD_mrpt-config=OFF
    -DBUILD_mrpt-containers=OFF
    -DBUILD_mrpt-core=OFF
    -DBUILD_mrpt-expr=OFF
    -DBUILD_mrpt-graphs=OFF
    -DBUILD_mrpt-graphslam=OFF
    -DBUILD_mrpt-gui=OFF
    -DBUILD_mrpt-hwdrivers=OFF
    -DBUILD_mrpt-img=OFF
    -DBUILD_mrpt-io=OFF
    -DBUILD_mrpt-kinematics=OFF
    -DBUILD_mrpt-maps=OFF
    -DBUILD_mrpt-math=OFF
    -DBUILD_mrpt-nav=OFF
    -DBUILD_mrpt-obs=OFF
    -DBUILD_mrpt-opengl=OFF
    -DBUILD_mrpt-poses=OFF
    -DBUILD_mrpt-random=OFF
#    -DBUILD_mrpt-ros2bridge=OFF
    -DBUILD_mrpt-rtti=OFF
    -DBUILD_mrpt-serialization=OFF
    -DBUILD_mrpt-slam=OFF
    -DBUILD_mrpt-system=OFF
    -DBUILD_mrpt-tclap=OFF
    -DBUILD_mrpt-tfest=OFF
    -DBUILD_mrpt-topography=OFF
    -DBUILD_mrpt-typemeta=OFF
    -DBUILD_mrpt-vision=OFF
  # no install during build
  INSTALL_COMMAND ""
  # Custom BUILD command to limit parallelization:
  BUILD_COMMAND ${CMAKE_COMMAND} --build ${CMAKE_BINARY_DIR}/mrpt-build/src/mrpt-build -j ${PYMRPT_MAXIMUM_PARALLELIZATION}
)

# Actual "install":
install(CODE "execute_process(COMMAND ${CMAKE_COMMAND} --build ${CMAKE_BINARY_DIR}/mrpt-build/src/mrpt-build --target install)")
