import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:camera/camera.dart';
import 'camera_screen.dart';

class GalleryScreen extends StatefulWidget {
  final List<CameraDescription> cameras;

  const GalleryScreen({super.key, required this.cameras});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final SupabaseClient supabase = Supabase.instance.client;
  final ImagePicker _picker = ImagePicker();

  bool _isLoading = false;
  List<FileObject> _uploadedImages = [];

  @override
  void initState() {
    super.initState();
    _fetchImages();
  }

  // Ambil gambar dan urutkan dari yang terbaru
  Future<void> _fetchImages() async {
    setState(() => _isLoading = true);
    try {
      final List<FileObject> objects = await supabase.storage.from('galeri').list();
      setState(() {
        _uploadedImages = objects.where((file) => file.name.contains('.')).toList();
      });
    } catch (e) {
      debugPrint('Error fetching images: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // Proses upload gambar
  Future<void> _processAndUpload(String path) async {
    setState(() => _isLoading = true);
    try {
      final file = File(path);
      final fileName = 'upload_${DateTime.now().millisecondsSinceEpoch}.jpg';
      
      await supabase.storage.from('galeri').upload(
        fileName,
        file,
        fileOptions: const FileOptions(cacheControl: '3600', upsert: false),
      );

      await _fetchImages(); // Refresh galeri otomatis
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload gagal: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _pickFromGallery() async {
    final XFile? pickedFile = await _picker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      await _processAndUpload(pickedFile.path);
    }
  }

  Future<void> _takeWithCustomCamera() async {
    if (widget.cameras.isEmpty) return;
    
    final String? photoPath = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CameraScreen(cameras: widget.cameras)),
    );
    
    if (photoPath != null) {
      await _processAndUpload(photoPath);
    }
  }

  // Menu popup dari bawah layar saat tombol (+) ditekan
  void _showAddPhotoModal() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Wrap(
              children: [
                ListTile(
                  leading: const Icon(Icons.photo_library, color: Colors.deepPurple),
                  title: const Text('Pilih dari Galeri HP'),
                  onTap: () {
                    Navigator.pop(context);
                    _pickFromGallery();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.camera_alt, color: Colors.deepPurple),
                  title: const Text('Ambil Foto Langsung'),
                  onTap: () {
                    Navigator.pop(context);
                    _takeWithCustomCamera();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Galeri', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        elevation: 0,
      ),
      body: Column(
        children: [
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: _uploadedImages.isEmpty && !_isLoading
                ? const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.photo_library_outlined, size: 80, color: Colors.grey),
                        SizedBox(height: 16),
                        Text('Galeri masih kosong.', style: TextStyle(color: Colors.grey, fontSize: 16)),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.only(bottom: 80), // Memberi ruang agar gambar bawah tidak tertutup FAB
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, 
                      crossAxisSpacing: 2, 
                      mainAxisSpacing: 2,  
                    ),
                    itemCount: _uploadedImages.length,
                    itemBuilder: (context, index) {
                      final file = _uploadedImages[index];
                      final imageUrl = supabase.storage.from('galeri').getPublicUrl(file.name);

                      return GestureDetector(
                        onTap: () async {
                          // Buka halaman layar penuh, tunggu kembalian (true jika dihapus)
                          final shouldRefresh = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => FullScreenImage(
                                imageUrl: imageUrl,
                                fileName: file.name,
                              ),
                            ),
                          );
                          
                          // Jika gambar dihapus di layar penuh, refresh galeri
                          if (shouldRefresh == true) {
                            _fetchImages();
                          }
                        },
                        // Hero widget untuk animasi membesar yang mulus
                        child: Hero(
                          tag: file.name,
                          child: Image.network(
                            imageUrl,
                            fit: BoxFit.cover,
                            loadingBuilder: (context, child, loadingProgress) {
                              if (loadingProgress == null) return child;
                              return Container(
                                color: Colors.grey[200],
                                child: const Center(
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddPhotoModal,
        tooltip: 'Tambah Foto',
        elevation: 4,
        child: const Icon(Icons.add),
      ),
    );
  }
}

// ============================================================================
// HALAMAN LAYAR PENUH (FULL SCREEN VIEWER)
// ============================================================================
class FullScreenImage extends StatefulWidget {
  final String imageUrl;
  final String fileName;

  const FullScreenImage({
    super.key,
    required this.imageUrl,
    required this.fileName,
  });

  @override
  State<FullScreenImage> createState() => _FullScreenImageState();
}

class _FullScreenImageState extends State<FullScreenImage> {
  bool _isDeleting = false;

  Future<void> _deleteImage() async {
    // Dialog Konfirmasi Hapus
    bool confirm = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus Gambar?'),
        content: const Text('Gambar ini akan dihapus permanen dari galeri.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
          TextButton(
            onPressed: () => Navigator.pop(context, true), 
            child: const Text('Hapus', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold))
          ),
        ],
      ),
    ) ?? false;

    if (!confirm) return;

    setState(() => _isDeleting = true);
    try {
      // Proses hapus dari Supabase
      await Supabase.instance.client.storage.from('galeri').remove([widget.fileName]);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gambar berhasil dihapus.')));
        // Kembali ke layar galeri dan beri kode "true" (artinya minta refresh)
        Navigator.pop(context, true); 
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal hapus: $e')));
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black, // Latar belakang hitam khas galeri
      appBar: AppBar(
        backgroundColor: Colors.transparent, // AppBar transparan
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          if (_isDeleting)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: SizedBox(
                width: 20, height: 20, 
                child: CircularProgressIndicator(color: Colors.redAccent, strokeWidth: 2)
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 28),
              tooltip: 'Hapus Foto',
              onPressed: _deleteImage,
            ),
        ],
      ),
      extendBodyBehindAppBar: true, // Agar gambar bisa sampai ke atas layar (di balik AppBar)
      body: Center(
        // InteractiveViewer memungkinkan pengguna melakukan pinch-to-zoom
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4.0,
          child: Hero(
            tag: widget.fileName, // Tag Hero harus sama dengan yang ada di GridView
            child: Image.network(
              widget.imageUrl,
              fit: BoxFit.contain, // Pastikan foto tidak terpotong di mode layar penuh
              width: double.infinity,
              height: double.infinity,
            ),
          ),
        ),
      ),
    );
  }
}