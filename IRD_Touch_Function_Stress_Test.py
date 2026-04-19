import cv2
import numpy as np
import pyrealsense2 as rs
import time
import os
import subprocess
import threading
import struct
import csv
class CameraApp:
   def __init__(self):
       self.pipeline = rs.pipeline()
       config = rs.config()
       config.enable_stream(rs.stream.color, 1280, 720, rs.format.bgr8, 30)
       config.enable_stream(rs.stream.depth, 1280, 720, rs.format.z16, 30)
       config.enable_stream(rs.stream.infrared, 1, 1280, 720, rs.format.y8, 30)
       config.enable_stream(rs.stream.infrared, 2, 1280, 720, rs.format.y8, 30)
       try:
           self.pipeline.start(config)
       except RuntimeError as e:
           print(f"❌ Camera startup failed: {e}")
           return
       self.last_fps_time = time.time()
       self.frame_count = 0
       self.current_fps = 0.0
       self.save_dir = "realsense_snapshots"
       os.makedirs(self.save_dir, exist_ok=True)
       self.colorizer = rs.colorizer()
       self.stop_device_check = False
       self.ird_count = 0
       self.touch_device_count = 0
       threading.Thread(target=self.periodic_check_usb_devices, daemon=True).start()
       self.touch_total_count = 0
       self.touch_device = "/dev/input/event8"
       self.stop_touch_counter = False
       threading.Thread(target=self.touch_click_counter, daemon=True).start()
       self.hourly_threshold = 3600
       self.hourly_touch_count = 0
       self.hourly_fps_sum = 0.0
       self.hourly_fps_count = 0
       self.last_hour_time = time.time()
       self.hourly_csv = "hourly_stats_all.csv"
       if not os.path.exists(self.hourly_csv):
           with open(self.hourly_csv, "w", newline="", encoding="utf-8") as f:
               writer = csv.writer(f)
               writer.writerow(["Time", "Number of touches per hour", "Average FPS per Hour"])
       print(f"📊 Hourly statistics will be continuously written: {os.path.abspath(self.hourly_csv)}")
       print(f"⏱️  Current statistical threshold: {self.hourly_threshold} seconds ({self.hourly_threshold/3600:.1f} Hour)")
       self.stop_hour_timer = False
       threading.Thread(target=self.hour_timer, daemon=True).start()
       self.run()
   def check_usb_devices(self):
       try:
           if not os.path.exists("/usr/bin/lsusb"):
               print("⚠️  The lsusb command was not found")
               return 0, 0
           lsusb_out = subprocess.check_output("lsusb", universal_newlines=True)
       except subprocess.CalledProcessError as e:
           print(f"❌ The execution of lsusb failed: {e}")
           return 0, 0
       except PermissionError:
           print("❌ Insufficient permissions prevent the execution of lsusb. Please try to run the script using sudo.")
           return 0, 0
       except Exception as e:
           print(f"❌ lsusb cannot be executed: {e}")
           return 0, 0
       ird_cnt = len([l for l in lsusb_out.splitlines() if "IRD" in l or "ird" in l])
       touch_cnt = len([l for l in lsusb_out.splitlines() if "Touch" in l or "touch" in l])
       return ird_cnt, touch_cnt
   def periodic_check_usb_devices(self, interval=5):
       while not self.stop_device_check:
           self.ird_count, self.touch_device_count = self.check_usb_devices()
           print(f"\rIRD: {self.ird_count}  Touch: {self.touch_device_count}", end="", flush=True)
           time.sleep(interval)
   def touch_click_counter(self):
       DEVICE = self.touch_device
       FORMAT = 'llHHI'
       EVENT_SIZE = struct.calcsize(FORMAT)
       print(f"\n📊 Start continuously counting touchscreen clicks... Equipment: {DEVICE}")
       try:
           with open(DEVICE, "rb") as f:
               while not self.stop_touch_counter:
                   event = f.read(EVENT_SIZE)
                   if not event or len(event) < EVENT_SIZE:
                       continue
                   (tv_sec, tv_usec, type_, code, value) = struct.unpack(FORMAT, event)
                   if type_ == 1 and code == 330 and value == 1:
                       self.touch_total_count += 1
                       self.hourly_touch_count += 1
                       print(f"\rTotal clicks: {self.touch_total_count}  FPS: {self.current_fps:.1f}", end="", flush=True)
       except KeyboardInterrupt:
           print("\nManual stop")
       except PermissionError:
           print("\n❌ Insufficient permission! Please run the script with sudo")
       except OSError:
           print(f"\n❌ The {DEVICE} is unavailable")
       timestamp = time.strftime("%Y-%m-%d %H:%M:%S")
       print(f"\n\n✅ Final statistics [{timestamp}]：")
       print(f"Total number of clicks: {self.touch_total_count} time")
   def hour_timer(self):
       """Hourly scheduled thread: Screenshot + statistics"""
       while not self.stop_hour_timer:
           now = time.time()
           next_hour = (now // self.hourly_threshold + 1) * self.hourly_threshold
           sleep_seconds = next_hour - now
           time.sleep(sleep_seconds)
           now = time.time()
           hour_ts = time.strftime("%Y-%m-%d %H:00:00")
           if hasattr(self, 'combined_frame'):
               ts = time.strftime("%Y%m%d_%H%M%S")
               filename = os.path.join(self.save_dir, f"rs_4view_{ts}.jpg")
               cv2.imwrite(filename, self.combined_frame)
               print(f"\n💾 Saved screenshot: {os.path.abspath(filename)}")
           if self.hourly_fps_count > 0:
               avg_fps = self.hourly_fps_sum / self.hourly_fps_count
           else:
               avg_fps = 0.0
           with open(self.hourly_csv, "a", newline="", encoding="utf-8") as f:
               writer = csv.writer(f)
               writer.writerow([hour_ts, self.hourly_touch_count, round(avg_fps, 2)])
           print(f"\n⏰ [{hour_ts}] The number of touches per hour: {self.hourly_touch_count} | Average FPS: {avg_fps:.2f}")
           print(f"✅ Hourly statistics have been added: {os.path.abspath(self.hourly_csv)}")
           self.hourly_touch_count = 0
           self.hourly_fps_sum = 0.0
           self.hourly_fps_count = 0
           self.last_hour_time = now
   def run(self):
       win_name = "RGB | Depth | IR Left | IR Right"
       cv2.namedWindow(win_name, cv2.WINDOW_NORMAL)
       screen_w, screen_h = 1920, 1080
       win_w, win_h = 1280, 720
       x = (screen_w - win_w) // 2
       y = (screen_h - win_h) // 4
       cv2.moveWindow(win_name, x, y)
       while True:
           try:
               frames = self.pipeline.wait_for_frames(10000)
           except RuntimeError as e:
               print(f"\n⏱️ Waiting frame timeout: {e}, retrying...")
               continue
           color_frame = frames.get_color_frame()
           depth_frame = frames.get_depth_frame()
           ir_left_frame = frames.get_infrared_frame(1)
           ir_right_frame = frames.get_infrared_frame(2)
           if not all([color_frame, depth_frame, ir_left_frame, ir_right_frame]):
               print("⚠️  Some frames are missing. Skip...")
               continue
           self.frame_count += 1
           now = time.time()
           if now - self.last_fps_time >= 0.2:
               self.current_fps = self.frame_count / (now - self.last_fps_time)
               self.frame_count = 0
               self.last_fps_time = now
               self.hourly_fps_sum += self.current_fps
               self.hourly_fps_count += 1
           color = np.asanyarray(color_frame.get_data())
           ir_l = np.asanyarray(ir_left_frame.get_data())
           ir_r = np.asanyarray(ir_right_frame.get_data())
           depth = np.asanyarray(self.colorizer.colorize(depth_frame).get_data())
           ir_l = cv2.cvtColor(ir_l, cv2.COLOR_GRAY2BGR)
           ir_r = cv2.cvtColor(ir_r, cv2.COLOR_GRAY2BGR)
           scale = 0.5
           color = cv2.resize(color, None, fx=scale, fy=scale)
           ir_l = cv2.resize(ir_l, None, fx=scale, fy=scale)
           ir_r = cv2.resize(ir_r, None, fx=scale, fy=scale)
           depth = cv2.resize(depth, None, fx=scale, fy=scale)
           top = np.hstack((color, depth))
           bot = np.hstack((ir_l, ir_r))
           self.combined_frame = np.vstack((top, bot))
           h, w = color.shape[:2]
           font = cv2.FONT_HERSHEY_SIMPLEX
           cv2.putText(self.combined_frame, "RGB", (10, 30), font, 1, (0,255,0), 2)
           cv2.putText(self.combined_frame, "Depth", (w+10, 30), font, 1, (0,255,0), 2)
           cv2.putText(self.combined_frame, "IR Left", (10, h+30), font, 1, (0,255,0), 2)
           cv2.putText(self.combined_frame, "IR Right", (w+10, h+30), font, 1, (0,255,0), 2)
           cv2.putText(self.combined_frame, f"FPS: {self.current_fps:.1f}", (10, self.combined_frame.shape[0] - 20),
                       font, 0.8, (0, 255, 255), 2)
           device_status = f"IRD: {self.ird_count} | Touch: {self.touch_device_count}"
           color_status = (0, 255, 0) if (self.ird_count == 2 and self.touch_device_count == 2) else (0, 0, 255)
           cv2.putText(self.combined_frame, device_status, (10, self.combined_frame.shape[0] - 50),
                       font, 0.8, color_status, 2)
           cv2.putText(self.combined_frame, f"Total Clicks: {self.touch_total_count}",
                       (10, self.combined_frame.shape[0] - 80), font, 0.8, (255, 0, 0), 2)
           cv2.imshow(win_name, self.combined_frame)
           if cv2.waitKey(1) & 0xFF == 27:
               self.stop_device_check = True
               self.stop_touch_counter = True
               self.stop_hour_timer = True
               break
       self.pipeline.stop()
       cv2.destroyAllWindows()
       print(f"\n✅ Exit. CSV statistics are calculated every hour: {os.path.abspath(self.hourly_csv)}")
if __name__ == "__main__":
   CameraApp()