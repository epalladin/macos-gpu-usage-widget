# SSH Server GPU Memory Tracking for macOS

Keep track of GPU memory usage across your remote servers. GPU Memory is a small, draggable desktop panel that reads `nvidia-smi` over SSH. It works with any host listed in `~/.ssh/config` that runs `nvidia-smi` and supports noninteractive SSH login.

<p align="center">
  <img src="docs/preview.png" width="380" alt="GPU Memory showing eight H100s and four L40S GPUs on two fictional servers, with one GPU at 95% memory usage">
  <br>
  <em>Sample data from two fictional servers</em>
</p>

Each row shows **used and total GPU memory in GiB** and the percentage in use. By default, bars turn orange at **90%**. Hover over a row for the GPU model and exact MiB values. The percentage measures memory use, so a GPU with a full memory bar may still have idle compute cores.

## Quick start

You'll need a Mac with Swift and the macOS SDK. If you haven't installed Apple's Command Line Tools, run `xcode-select --install` first.

### 1. Check your SSH connection

Choose a named host from `~/.ssh/config`. For example, an entry for a server you call `training-demo` might look like this:

```sshconfig
Host training-demo
    HostName gpu.example.com
    User ubuntu
```

Replace the example hostname and username with your own. Connect once in Terminal to verify the server's host key, then confirm that the following command lists your GPUs without prompting for a password:

```sh
ssh -o BatchMode=yes training-demo nvidia-smi -L
```

### 2. Build and launch

From the repository root, run:

```sh
./build.sh
open "build/GPU Memory.app"
```

The build script compiles the Swift sources and signs the app locally. You can move the app to your Applications folder after building.

### 3. Choose servers

The first launch starts with **no servers selected**. Click the **sliders** icon, search for your SSH aliases, check the servers you want, and click **Save**. The app remembers your selection on this Mac.

## Using the panel

| Action | How |
| --- | --- |
| Refresh readings | Click the circular arrow or choose **Refresh Now** from the chip menu. |
| Move the panel | Drag the title in the standard panel or the grip beside the chip in the other layouts. |
| Resize the panel | Move just inside any edge or corner until the resize cursor appears, then drag. In the standard layout, width scales the text and bars, and height changes how many rows fit. |
| Keep it visible | Click the pin beside Refresh or choose **Pin the window** from the chip menu. A filled pin keeps the panel above normal windows and standard floating palettes, even when another app has focus. The setting survives a restart. |
| Hide or reopen | Click **×** or choose **Collapse to Chip**. Click the small floating chip to restore the panel, or choose **Show GPU Memory** from the macOS menu bar chip. |
| Stop polling | Choose **Quit GPU Memory** in the menu bar. Choose **Refresh Interval → Manual** to pause automatic polling without quitting. |

## Display modes

Open the chip menu in the panel or macOS menu bar to switch layouts.

- **Super Compact** shows each server name and one unlabeled memory bar per GPU. With Horizontal off, you can resize it down to 128 × 96 points. At narrow widths, use the chip menu to pin the window, refresh, or choose servers. Scroll vertically for additional GPU rows.
- **Horizontal** places a strip beneath the macOS menu bar on first use. Scroll sideways to see servers or GPUs that do not fit. If you want it to stay visible over other apps, turn on **Pin the window**.

You can turn both modes on together. The app remembers your selections and saves the size and position of each layout separately.

## Polling and VPN access

Open the chip menu and choose **Refresh Interval** to select 10 seconds, 30 seconds (default), 1 minute, 5 minutes, or Manual. Automatic polling slows to once every five minutes per server while the panel is collapsed.

When a server fails, its next retry waits at least 30 seconds, then 1, 2, 5, and 10 minutes on successive failures. Your selected interval and the collapsed interval still apply if they are longer. A successful reading resets that server's backoff. When macOS reports a network reconnection or a newly available interface, the expanded panel can retry failed servers early. Some VPNs reconnect without a detectable network change. Click **Refresh Now** after connecting to try immediately.

During automatic monitoring, the app reuses SSH connections through private sockets. Idle connections expire after six minutes, and Manual refresh uses a one-off SSH connection. The app reads your existing SSH configuration and applies its connection options only to its own SSH commands.

## Customize colors

Click the chip in the panel or the macOS menu bar and choose **Customize Colors…**. Click a swatch to change it with the macOS color picker. Scroll down for controls, status indicators and the collapsed chip. The menu bar icon follows macOS until you choose a custom color.

Changes appear immediately and are saved on this Mac. **Restore Defaults** resets only the colors, leaving your server selection and pin setting intact. If the panel becomes hard to read, you can still open the editor from the menu bar.

## Troubleshooting

**A host is missing from the picker.** Use an explicit `Host` alias in `~/.ssh/config` or an included file. Wildcard patterns such as `Host *` are skipped. Reopen the picker after editing your config.

**A server shows an error.** Test the same SSH and GPU query from Terminal, substituting your alias:

```sh
"build/GPU Memory.app/Contents/MacOS/GPUMemory" --check training-demo
```

You can pass several aliases separated by spaces. The check exits with a nonzero status if any server fails. For authentication errors, check that your key is available to SSH without an interactive prompt. For command errors, confirm that `nvidia-smi` is on the remote noninteractive shell's PATH.

## Privacy

The app uses macOS's `/usr/bin/ssh` for authentication and requires known host keys. It saves selected aliases in local macOS preferences and holds readings in memory. The app does not copy private keys into the project. If you share a screenshot, check it for server names and workload data first.
