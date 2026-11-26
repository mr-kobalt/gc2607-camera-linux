# relayd 0.1.5 can leave its output appsrc task spinning after the last V4L2
# consumer closes, retaining the whole unbounded queue (observed: 8.2 GB RSS,
# 100% CPU, gst_mini_object_unlock assertion spam). The patch exits on the
# zero-usage event and on output-pipeline errors so systemd can start a clean
# instance; the v4l2loopback device node itself persists across the restart.
{ relayd }:

relayd.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./v4l2-relayd-idle-exit.patch ];
})
