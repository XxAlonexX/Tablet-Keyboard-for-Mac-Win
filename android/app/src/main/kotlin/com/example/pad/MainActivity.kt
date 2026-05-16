package com.example.pad

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHidDevice
import android.bluetooth.BluetoothHidDeviceAppQosSettings
import android.bluetooth.BluetoothHidDeviceAppSdpSettings
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
	private val channelName = "pad/hid"
	private val permissionRequestCode = 1101
	private val executor = Executors.newSingleThreadExecutor()
	private var pendingPermissionResult: MethodChannel.Result? = null
	private var pendingInitResult: MethodChannel.Result? = null
	private var bluetoothAdapter: BluetoothAdapter? = null
	private var bluetoothHidDevice: BluetoothHidDevice? = null
	private var currentDevice: BluetoothDevice? = null
	private var isRegistered = false
	private var serviceListener: BluetoothProfile.ServiceListener? = null

	private val hidDescriptor: ByteArray = intArrayOf(
		0x05, 0x01, // Usage Page (Generic Desktop)
		0x09, 0x06, // Usage (Keyboard)
		0xA1, 0x01, // Collection (Application)
		0x85, 0x01, // Report ID (1)
		0x05, 0x07, // Usage Page (Key Codes)
		0x19, 0xE0,
		0x29, 0xE7,
		0x15, 0x00,
		0x25, 0x01,
		0x75, 0x01,
		0x95, 0x08,
		0x81, 0x02,
		0x95, 0x01,
		0x75, 0x08,
		0x81, 0x01,
		0x95, 0x05,
		0x75, 0x01,
		0x05, 0x08,
		0x19, 0x01,
		0x29, 0x05,
		0x91, 0x02,
		0x95, 0x01,
		0x75, 0x03,
		0x91, 0x01,
		0x95, 0x06,
		0x75, 0x08,
		0x15, 0x00,
		0x26, 0xFF, 0x00,
		0x05, 0x07,
		0x19, 0x00,
		0x2A, 0xFF, 0x00,
		0x81, 0x00,
		0xC0,
		0x05, 0x01, // Usage Page (Generic Desktop)
		0x09, 0x02, // Usage (Mouse)
		0xA1, 0x01, // Collection (Application)
		0x85, 0x02, // Report ID (2)
		0x09, 0x01, // Usage (Pointer)
		0xA1, 0x00, // Collection (Physical)
		0x05, 0x09, // Usage Page (Buttons)
		0x19, 0x01,
		0x29, 0x03,
		0x15, 0x00,
		0x25, 0x01,
		0x95, 0x03,
		0x75, 0x01,
		0x81, 0x02,
		0x95, 0x01,
		0x75, 0x05,
		0x81, 0x01,
		0x05, 0x01,
		0x09, 0x30,
		0x09, 0x31,
		0x09, 0x38,
		0x15, 0x81,
		0x25, 0x7F,
		0x75, 0x08,
		0x95, 0x03,
		0x81, 0x06,
		0xC0,
		0xC0
	).map { it.toByte() }.toByteArray()

	private val hidCallback = object : BluetoothHidDevice.Callback() {
		override fun onAppStatusChanged(pluggedDevice: BluetoothDevice?, registered: Boolean) {
			isRegistered = registered
			pendingInitResult?.let { result ->
				if (registered) {
					result.success(true)
				} else {
					result.error("register_failed", "Failed to register HID app", null)
				}
			}
			pendingInitResult = null
		}

		override fun onConnectionStateChanged(device: BluetoothDevice?, state: Int) {
			if (device == null) {
				return
			}
			if (state == BluetoothProfile.STATE_CONNECTED) {
				currentDevice = device
			} else if (state == BluetoothProfile.STATE_DISCONNECTED) {
				if (currentDevice?.address == device.address) {
					currentDevice = null
				}
			}
		}
	}

	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)
		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
			.setMethodCallHandler { call, result ->
				when (call.method) {
					"requestPermissions" -> requestBluetoothPermissions(result)
					"initHid" -> initHid(result)
					"makeDiscoverable" -> makeDiscoverable(result)
					"getBondedDevices" -> getBondedDevices(result)
					"connect" -> connectDevice(call.argument<String>("address"), result)
					"disconnect" -> disconnectDevice(call.argument<String>("address"), result)
					"sendKeyPress" -> sendKeyPress(
						call.argument<Int>("keyCode"),
						call.argument<Int>("modifier"),
						result
					)
					"sendMouseMove" -> sendMouseMove(
						call.argument<Int>("dx"),
						call.argument<Int>("dy"),
						call.argument<Int>("wheel"),
						call.argument<Int>("buttons"),
						result
					)
					"sendMouseButton" -> sendMouseButton(call.argument<Int>("buttons"), result)
					else -> result.notImplemented()
				}
			}
	}

	override fun onRequestPermissionsResult(
		requestCode: Int,
		permissions: Array<out String>,
		grantResults: IntArray
	) {
		if (requestCode == permissionRequestCode) {
			val granted = grantResults.isNotEmpty() && grantResults.all {
				it == PackageManager.PERMISSION_GRANTED
			}
			pendingPermissionResult?.success(granted)
			pendingPermissionResult = null
		} else {
			super.onRequestPermissionsResult(requestCode, permissions, grantResults)
		}
	}

	private fun requestBluetoothPermissions(result: MethodChannel.Result) {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
			result.success(true)
			return
		}
		val required = listOf(
			Manifest.permission.BLUETOOTH_CONNECT,
			Manifest.permission.BLUETOOTH_SCAN,
			Manifest.permission.BLUETOOTH_ADVERTISE
		)
		val missing = required.filter {
			ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
		}
		if (missing.isEmpty()) {
			result.success(true)
			return
		}
		pendingPermissionResult = result
		ActivityCompat.requestPermissions(this, missing.toTypedArray(), permissionRequestCode)
	}

	private fun initHid(result: MethodChannel.Result) {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
			result.error("unsupported", "Bluetooth HID requires Android 9 (API 28)+", null)
			return
		}
		if (!hasBluetoothPermission()) {
			result.error("permission", "Bluetooth permission not granted", null)
			return
		}
		val manager = getSystemService(BLUETOOTH_SERVICE) as BluetoothManager
		val adapter = manager.adapter
		if (adapter == null || !adapter.isEnabled) {
			result.error("disabled", "Bluetooth is disabled", null)
			return
		}
		bluetoothAdapter = adapter
		if (isRegistered) {
			result.success(true)
			return
		}
		pendingInitResult = result
		if (serviceListener == null) {
			serviceListener = object : BluetoothProfile.ServiceListener {
				override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
					if (profile == BluetoothProfile.HID_DEVICE) {
						bluetoothHidDevice = proxy as BluetoothHidDevice
						registerHidApp()
					}
				}

				override fun onServiceDisconnected(profile: Int) {
					if (profile == BluetoothProfile.HID_DEVICE) {
						bluetoothHidDevice = null
					}
				}
			}
		}
		adapter.getProfileProxy(this, serviceListener, BluetoothProfile.HID_DEVICE)
	}

	private fun registerHidApp() {
		val hidDevice = bluetoothHidDevice ?: run {
			pendingInitResult?.error("service", "HID service not available", null)
			pendingInitResult = null
			return
		}
		val sdp = BluetoothHidDeviceAppSdpSettings(
			"Pad",
			"Pad Keyboard and Trackpad",
			"Pad",
			BluetoothHidDevice.SUBCLASS1_COMBO,
			hidDescriptor
		)
		val qos = BluetoothHidDeviceAppQosSettings(
			BluetoothHidDeviceAppQosSettings.SERVICE_BEST_EFFORT,
			800,
			9,
			0,
			11250,
			BluetoothHidDeviceAppQosSettings.MAX
		)
		hidDevice.registerApp(sdp, null, qos, executor, hidCallback)
	}

	private fun makeDiscoverable(result: MethodChannel.Result) {
		if (!hasBluetoothPermission()) {
			result.error("permission", "Bluetooth permission not granted", null)
			return
		}
		val intent = Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
		intent.putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120)
		startActivity(intent)
		result.success(true)
	}

	private fun getBondedDevices(result: MethodChannel.Result) {
		if (!hasBluetoothPermission()) {
			result.error("permission", "Bluetooth permission not granted", null)
			return
		}
		val adapter = bluetoothAdapter
		if (adapter == null) {
			result.success(emptyList<Any>())
			return
		}
		val devices = adapter.bondedDevices.map { device ->
			mapOf(
				"name" to (device.name ?: device.address),
				"address" to device.address
			)
		}
		result.success(devices)
	}

	private fun connectDevice(address: String?, result: MethodChannel.Result) {
		if (!hasBluetoothPermission()) {
			result.error("permission", "Bluetooth permission not granted", null)
			return
		}
		if (address.isNullOrBlank()) {
			result.error("argument", "Missing device address", null)
			return
		}
		val adapter = bluetoothAdapter
		val hidDevice = bluetoothHidDevice
		if (adapter == null || hidDevice == null) {
			result.error("service", "Bluetooth HID not initialized", null)
			return
		}
		val device = adapter.getRemoteDevice(address)
		val ok = hidDevice.connect(device)
		if (ok) {
			currentDevice = device
		}
		result.success(ok)
	}

	private fun disconnectDevice(address: String?, result: MethodChannel.Result) {
		if (!hasBluetoothPermission()) {
			result.error("permission", "Bluetooth permission not granted", null)
			return
		}
		if (address.isNullOrBlank()) {
			result.error("argument", "Missing device address", null)
			return
		}
		val adapter = bluetoothAdapter
		val hidDevice = bluetoothHidDevice
		if (adapter == null || hidDevice == null) {
			result.error("service", "Bluetooth HID not initialized", null)
			return
		}
		val device = adapter.getRemoteDevice(address)
		hidDevice.disconnect(device)
		if (currentDevice?.address == address) {
			currentDevice = null
		}
		result.success(true)
	}

	private fun sendKeyPress(keyCode: Int?, modifier: Int?, result: MethodChannel.Result) {
		val device = currentDevice
		val hidDevice = bluetoothHidDevice
		if (device == null || hidDevice == null) {
			result.error("connection", "No active host connected", null)
			return
		}
		val key = keyCode ?: run {
			result.error("argument", "Missing keyCode", null)
			return
		}
		val mod = modifier ?: 0
		val report = ByteArray(8)
		report[0] = mod.toByte()
		report[1] = 0x00
		report[2] = key.toByte()
		hidDevice.sendReport(device, 1, report)
		val release = ByteArray(8)
		hidDevice.sendReport(device, 1, release)
		result.success(true)
	}

	private fun sendMouseMove(dx: Int?, dy: Int?, wheel: Int?, buttons: Int?, result: MethodChannel.Result) {
		val device = currentDevice
		val hidDevice = bluetoothHidDevice
		if (device == null || hidDevice == null) {
			result.error("connection", "No active host connected", null)
			return
		}
		val report = ByteArray(4)
		report[0] = (buttons ?: 0).toByte()
		report[1] = (dx ?: 0).toByte()
		report[2] = (dy ?: 0).toByte()
		report[3] = (wheel ?: 0).toByte()
		hidDevice.sendReport(device, 2, report)
		result.success(true)
	}

	private fun sendMouseButton(buttons: Int?, result: MethodChannel.Result) {
		val device = currentDevice
		val hidDevice = bluetoothHidDevice
		if (device == null || hidDevice == null) {
			result.error("connection", "No active host connected", null)
			return
		}
		val pressed = (buttons ?: 0).toByte()
		hidDevice.sendReport(device, 2, byteArrayOf(pressed, 0x00, 0x00, 0x00))
		hidDevice.sendReport(device, 2, byteArrayOf(0x00, 0x00, 0x00, 0x00))
		result.success(true)
	}

	private fun hasBluetoothPermission(): Boolean {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
			return true
		}
		val connectGranted = ContextCompat.checkSelfPermission(
			this,
			Manifest.permission.BLUETOOTH_CONNECT
		) == PackageManager.PERMISSION_GRANTED
		val scanGranted = ContextCompat.checkSelfPermission(
			this,
			Manifest.permission.BLUETOOTH_SCAN
		) == PackageManager.PERMISSION_GRANTED
		val advertiseGranted = ContextCompat.checkSelfPermission(
			this,
			Manifest.permission.BLUETOOTH_ADVERTISE
		) == PackageManager.PERMISSION_GRANTED
		return connectGranted && scanGranted && advertiseGranted
	}
}
