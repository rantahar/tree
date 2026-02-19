class_name SingleVoxelGenerator
extends VoxelGeneratorScript

# Generates exactly one solid voxel at world position (0, 0, 0).
func _generate_block(buffer: VoxelBuffer, origin: Vector3i, lod: int) -> void:
	if lod != 0:
		return
	var size := buffer.get_size()
	var lx := -origin.x
	var ly := -origin.y
	var lz := -origin.z
	if lx >= 0 and lx < size.x and ly >= 0 and ly < size.y and lz >= 0 and lz < size.z:
		buffer.set_voxel(1, lx, ly, lz, VoxelBuffer.CHANNEL_TYPE)
