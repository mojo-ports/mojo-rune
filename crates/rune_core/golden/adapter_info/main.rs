// Golden reference: prints adapter_info values for the Mojo port to match.
#[path = "../../../../upstream/src/crates/rune-core/src/adapter_info.rs"]
mod adapter_info;

use adapter_info::{AdapterInfo, Backend, DeviceType, MAXIMUM_SUBGROUP_MAX_SIZE, MINIMUM_SUBGROUP_MIN_SIZE};

fn main() {
    println!("consts {MINIMUM_SUBGROUP_MIN_SIZE} {MAXIMUM_SUBGROUP_MAX_SIZE}");
    for b in Backend::ALL {
        println!("backend {} {}", b as u8, b.to_str());
    }
    for d in [DeviceType::Other, DeviceType::IntegratedGpu, DeviceType::DiscreteGpu, DeviceType::VirtualGpu, DeviceType::Cpu] {
        println!("device {}", d as u8);
    }
    let mut info = AdapterInfo::new(DeviceType::DiscreteGpu, Backend::Metal);
    println!("default device={} backend={} min={} max={} transient={:?}", info.device_type as u8, info.backend.to_str(), info.subgroup_min_size, info.subgroup_max_size, info.transient_saves_memory);
    info.name = "Apple M3".to_string();
    info.vendor = 0x106b;
    info.device = 0x1234;
    info.device_pci_bus_id = "0000:01:00.0".to_string();
    info.driver = "metal".to_string();
    info.driver_info = "rev 2".to_string();
    info.transient_saves_memory = Some(true);
    println!("set name={} vendor={} device={} pci={} driver={} info={} transient={:?}", info.name, info.vendor, info.device, info.device_pci_bus_id, info.driver, info.driver_info, info.transient_saves_memory);
    info.transient_saves_memory = Some(false);
    println!("transient={:?} eq={}", info.transient_saves_memory, info == info.clone());
}
