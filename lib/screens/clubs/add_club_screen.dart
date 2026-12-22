import 'package:drivelife/utils/image_decode.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drivelife/api/club_api_service.dart';
import 'package:drivelife/api/posts_api.dart';
import 'package:drivelife/models/club_api_models.dart';
import 'package:drivelife/models/event_media.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill_delta_from_html/flutter_quill_delta_from_html.dart';
import 'package:fluttertagger/fluttertagger.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:google_places_flutter/google_places_flutter.dart';
import 'package:google_places_flutter/model/prediction.dart';
import 'package:vsc_quill_delta_to_html/vsc_quill_delta_to_html.dart';
import 'package:shimmer/shimmer.dart';

class CreateClubScreen extends StatefulWidget {
  final String? existingClubId;

  const CreateClubScreen({super.key, this.existingClubId});

  @override
  State<CreateClubScreen> createState() => _CreateClubScreenState();
}

class _CreateClubScreenState extends State<CreateClubScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _formKey = GlobalKey<FormState>();
  final ImagePicker _imagePicker = ImagePicker();

  // Controllers
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _locationController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _websiteController = TextEditingController();
  final TextEditingController _facebookController = TextEditingController();
  final TextEditingController _instagramController = TextEditingController();
  final TextEditingController _merchandiseController = TextEditingController();

  final QuillController _descriptionController = QuillController.basic();
  final QuillController _termsController = QuillController.basic();

  final FocusNode _locationFocusNode = FocusNode();

  String? _clubId;
  String? _clubType;
  bool _isLoadingClub = false;

  // Location data
  String _locationName = '';
  String _latitude = '';
  String _longitude = '';
  String _selectedCountry = 'gb';

  // Images
  ImageData? _logoImage;
  ImageData? _coverImage;
  bool _isLogoUploaded = false;
  bool _isCoverUploaded = false;

  List<ClubCategory> _availableCategories = [];
  bool _isLoadingCategories = true;
  final Set<int> _selectedCategoryIds = {}; // Store term IDs instead of names

  // Location Type
  /// club_location_type: 1 national, 2 local, 3 worldwide.
  ///
  /// 2 is the default and the value every group created before this has.
  /// Worldwide had to be a number nothing already uses — making it 2 would
  /// have turned every local group in the database into a worldwide one.
  int _locationType = 2;

  // Membership Questions
  final List<TextEditingController> _questionControllers = [];

  // Club Administrators
  final List<ClubAdministrator> _administrators = [];
  final TextEditingController _adminEmailController = TextEditingController();
  final FlutterTaggerController userSearchController =
      FlutterTaggerController();

  // State
  bool _isLoading = false;
  bool _isPublished = false;

  // Track which tabs have been loaded
  final Set<int> _loadedTabs = {0}; // First tab loaded by default
  late ThemeProvider theme;

  @override
  void initState() {
    super.initState();

    theme = Provider.of<ThemeProvider>(context, listen: false);

    _tabController = TabController(length: 6, vsync: this);
    _tabController.addListener(_onTabChanged);

    if (widget.existingClubId != null) {
      _clubId = widget.existingClubId;
      print('Editing existing group with ID: $_clubId');
      _loadExistingData();
    }

    _selectedCountry =
        Provider.of<UserProvider>(
          context,
          listen: false,
        ).user?.lastLocation?.country ??
        'gb';
  }

  Future<ImageData> _fileToImageData(File file) async {
    final bytes = await file.readAsBytes();
    final base64String = base64Encode(bytes);

    final lower = file.path.toLowerCase();
    String mimeType;
    String extension;

    if (lower.endsWith('.png')) {
      mimeType = 'image/png';
      extension = '.png';
    } else if (lower.endsWith('.webp')) {
      mimeType = 'image/webp';
      extension = '.webp';
    } else {
      mimeType = 'image/jpeg';
      extension = '.jpg';
    }

    return ImageData(
      file: file,
      base64: base64String,
      mimeType: mimeType,
      extension: extension,
    );
  }

  void _onTabChanged() {
    setState(() {
      if (!_loadedTabs.contains(_tabController.index)) {
        _loadedTabs.add(_tabController.index);
      }
    });
  }

  Future<void> _loadExistingData() async {
    setState(() => _isLoadingClub = true);
    try {
      // Fetch club details using the new API service
      final response = await ClubApiService.getClubEditData(_clubId!);

      if (!response.success || response.data == null) {
        throw Exception(response.message ?? 'Failed to load group data');
      }

      final club = response.data!;

      // ✅ Load available categories from API response
      _availableCategories = club.categories.available
          .map(
            (cat) => ClubCategory(
              termId: cat.termId,
              name: cat.name,
              slug: cat.slug,
            ),
          )
          .toList();

      // Basic details
      _titleController.text = club.clubTitle;
      _selectedCategoryIds.clear();
      _selectedCategoryIds.addAll(club.categories.selected);
      _locationType = club.clubLocationType;

      // Location details
      _locationController.text = club.clubLocation;
      _latitude = club.latitude;
      _longitude = club.longitude;
      _locationName = club.clubLocation;

      // Contact & Social details
      _emailController.text = club.clubEmail;
      _websiteController.text = club.website;
      _facebookController.text = club.facebook;
      _instagramController.text = club.instagram;
      _merchandiseController.text = club.merchandiseLink;

      _isPublished = club.status == 'publish';

      // Load description (convert HTML to Quill Delta)
      if (club.description.isNotEmpty) {
        try {
          final delta = HtmlToDelta().convert(club.description);
          _descriptionController.document = Document.fromDelta(delta);
        } catch (e) {
          print('Error converting description HTML to Quill: $e');
          // _descriptionController.document = Document()
          // ..insert(0, club.description);
        }
      }

      // Load terms (convert HTML to Quill Delta)
      if (club.clubTerms.isNotEmpty) {
        try {
          final delta = HtmlToDelta().convert(club.clubTerms);
          _termsController.document = Document.fromDelta(delta);
        } catch (e) {
          print('Error converting terms HTML to Quill: $e');
          // _termsController.document = Document()..insert(0, club.clubTerms);
        }
      }

      // Load membership questions
      _questionControllers.clear();
      for (var question in club.membershipQuestions) {
        final controller = TextEditingController(text: question);
        _questionControllers.add(controller);
      }

      // Ensure at least one question controller exists
      if (_questionControllers.isEmpty) {
        _questionControllers.add(TextEditingController());
      }

      // Load administrators
      _administrators.clear();
      _administrators.addAll(club.administrators);

      // Load cover image
      if (club.coverImage != null && club.coverImage!.isNotEmpty) {
        _coverImage = ImageData(
          file: File(''),
          base64: '',
          mimeType: '',
          extension: '',
          isUploaded: true,
          remoteUrl: club.coverImage!,
        );
        _isCoverUploaded = true;
      }

      // Load logo image
      if (club.logo != null && club.logo!.isNotEmpty) {
        _logoImage = ImageData(
          file: File(''),
          base64: '',
          mimeType: '',
          extension: '',
          isUploaded: true,
          remoteUrl: club.logo!,
        );
        _isLogoUploaded = true;
      }

      // ✅ Mark categories as loaded
      _isLoadingCategories = false;

      setState(() {});
    } catch (e) {
      _showError('Failed to load group: $e');
    } finally {
      setState(() {
        _isLoadingClub = false;
        _isLoadingCategories = false; // ✅ Stop loading categories on error too
      });
    }
  }

  Future<void> _pickImage(bool isLogo) async {
    final XFile? image = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1920,
      maxHeight: 1080,
      imageQuality: 85,
    );

    if (image != null) {
      final imageData = await _fileToImageData(File(image.path));
      setState(() {
        if (isLogo) {
          _logoImage = imageData;
          _isLogoUploaded = false;
        } else {
          _coverImage = imageData;
          _isCoverUploaded = false;
        }
      });
    }
  }

  void _addMembershipQuestion() {
    setState(() {
      _questionControllers.add(TextEditingController());
    });
  }

  void _removeMembershipQuestion(int index) {
    setState(() {
      _questionControllers[index].dispose();
      _questionControllers.removeAt(index);
    });
  }

  Future<void> _addAdministrator(int userId, String username) async {
    // final email = _adminEmailController.text.trim();
    // if (email.isEmpty || !email.contains('@')) {
    //   _showError('Please enter a valid email address');
    //   return;
    // }

    setState(() => _isLoading = true);

    try {
      final response = await ClubApiService.inviteClubAdmin(_clubId!, userId);

      if (response.success && response.data != null) {
        setState(() {
          _administrators.add(response.data!);
          _adminEmailController.clear();
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Administrator invited successfully'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        throw Exception(response.message ?? 'Failed to invite administrator');
      }
    } catch (e) {
      _showError('Failed to invite administrator: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _removeAdministrator(int index) async {
    final admin = _administrators[index];

    setState(() => _isLoading = true);

    try {
      final response = await ClubApiService.removeClubAdmin(
        _clubId!,
        userId: admin.userId,
        invitationId: admin.invitationId,
      );

      if (response.success) {
        setState(() {
          _administrators.removeAt(index);
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Administrator removed successfully'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        throw Exception(response.message ?? 'Failed to remove administrator');
      }
    } catch (e) {
      _showError('Failed to remove administrator: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _validateAndCreate() {
    // Validate required fields
    if (_titleController.text.trim().isEmpty) {
      _showError('Group title is required');
      _tabController.animateTo(0);
      return;
    }

    // Club email is required for new clubs
    if (_emailController.text.trim().isEmpty) {
      _showError('Group email is required');
      _tabController.animateTo(1);
      return;
    }

    if (_selectedCategoryIds.isEmpty) {
      // ✅ Changed
      _showError('Please select at least one category');
      _tabController.animateTo(0);
      return;
    }

    if (_locationType == 2) {
      // ✅ Changed from 'local' to 2
      if (_locationController.text.trim().isEmpty &&
          widget.existingClubId == null) {
        _showError('Group location is required');
        _tabController.animateTo(0);
        return;
      }
    }

    // Show publish modal
    // _showPublishModal();
    _saveClub(publish: _isPublished);
  }

  String _getQuillContentAsHtml(QuillController controller) {
    try {
      final delta = controller.document.toDelta();
      final operations = delta.toJson();

      final converter = QuillDeltaToHtmlConverter(
        List.castFrom(operations),
        ConverterOptions.forEmail(),
      );

      final html = converter.convert();

      return html.trim().isEmpty ? '' : html;
    } catch (e) {
      print('Error converting Quill to HTML: $e');
      final plainText = controller.document.toPlainText();
      return plainText.trim().isEmpty ? '' : '<p>${plainText.trim()}</p>';
    }
  }

  Future<void> _showUploadProgress(String clubId) async {
    final ValueNotifier<double> progressNotifier = ValueNotifier<double>(0);
    final ValueNotifier<String> statusNotifier = ValueNotifier<String>(
      'Preparing upload...',
    );

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: ValueListenableBuilder<double>(
          valueListenable: progressNotifier,
          builder: (context, progress, child) {
            return ValueListenableBuilder<String>(
              valueListenable: statusNotifier,
              builder: (context, status, child) {
                return AlertDialog(
                  backgroundColor: Colors.white,
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Uploading Images',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 24),
                      CircularProgressIndicator(
                        value: progress / 100,
                        backgroundColor: Colors.grey.shade200,
                        color: theme.primaryColor,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '${progress.toStringAsFixed(0)}%',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        status,
                        style: TextStyle(color: Colors.grey.shade600),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );

    try {
      // Upload logo (only if not already uploaded)
      if (_logoImage != null && !_isLogoUploaded) {
        statusNotifier.value = 'Uploading logo...';
        print('📤 Starting logo upload...');

        await ClubApiService.uploadClubImages(
          clubId: clubId,
          images: [_logoImage!],
          type: 'logo',
          onProgress: (progress) {
            print('📊 Logo progress: ${progress.toStringAsFixed(1)}%');
            progressNotifier.value = progress;
          },
        );

        setState(() {
          _isLogoUploaded = true;
        });
        print('✅ Logo uploaded');
      }

      // Upload cover image (only if not already uploaded)
      if (_coverImage != null && !_isCoverUploaded) {
        statusNotifier.value = 'Uploading cover image...';
        progressNotifier.value = 0;
        print('📤 Starting cover image upload...');

        await ClubApiService.uploadClubImages(
          clubId: clubId,
          images: [_coverImage!],
          type: 'cover',
          onProgress: (progress) {
            print('📊 Cover progress: ${progress.toStringAsFixed(1)}%');
            progressNotifier.value = progress;
          },
        );

        setState(() {
          _isCoverUploaded = true;
        });
        print('✅ Cover image uploaded');
      }

      progressNotifier.dispose();
      statusNotifier.dispose();

      if (mounted) {
        Navigator.of(context).pop(); // Close progress dialog

        Navigator.of(context).pop(true); // Close screen

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Group saved successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      print('❌ Upload error: $e');
      progressNotifier.dispose();
      statusNotifier.dispose();

      if (mounted) {
        Navigator.of(context).pop(); // Close progress dialog

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _loadManagedClubs() async {
    final accountManager = Provider.of<AccountManager>(context, listen: false);
    final authService = AuthService();

    final activeAccount = accountManager.activeAccount;

    // ✅ Only load if we're on a USER account (not club/venue)
    if (activeAccount == null || !activeAccount.isUserAccount) {
      print('⏭️ Skipping entity load - not a user account');
      return;
    }

    final user = activeAccount.user;
    final token = await authService.getToken();

    if (token == null) return;

    // ✅ Check if we already have entities for this user
    final existingEntities = accountManager.getEntitiesForUser(user.id);

    if (existingEntities.isNotEmpty) {
      print(
        '✅ Already have ${existingEntities.length} entities for user ${user.id}',
      );
    }

    print('🔄 Loading managed entities for user ${user.id}');
    await accountManager.loadManagedEntities(user.id, token);
  }

  Future<void> _saveClub({required bool publish}) async {
    setState(() => _isLoading = true);

    final description = _getQuillContentAsHtml(_descriptionController);
    final terms = _getQuillContentAsHtml(_termsController);

    try {
      // Prepare update request
      final updateRequest = ClubUpdateRequest(
        status: publish ? 'publish' : 'draft',
        clubTitle: _titleController.text.trim(),
        categories: _selectedCategoryIds.toList(),
        clubLocationType: _locationType,
        clubLocation: _locationName,
        latitude: _latitude,
        longitude: _longitude,
        clubEmail: _emailController.text.trim(),
        website: _websiteController.text.trim(),
        facebook: _facebookController.text.trim(),
        instagram: _instagramController.text.trim(),
        merchandiseLink: _merchandiseController.text.trim(),
        description: description,
        clubTerms: terms,
        membershipQuestions: _questionControllers
            .map((c) => c.text.trim())
            .where((q) => q.isNotEmpty)
            .toList(),
      );

      print('💾 Updating group: $_clubId');
      print('📋 Update Request: ${updateRequest.toJson()}');

      final response = await ClubApiService.updateClubData(
        _clubId!,
        updateRequest,
      );

      if (!mounted) return;

      if (response.success) {
        _loadManagedClubs();

        print('🎉 Group data saved successfully');

        // Check if there are new images to upload
        bool hasNewLogoImage = _logoImage != null && !_isLogoUploaded;
        bool hasNewCoverImage = _coverImage != null && !_isCoverUploaded;

        if (hasNewLogoImage || hasNewCoverImage) {
          await _showUploadProgress(_clubId!);
        } else {
          Navigator.pop(context, true);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                publish
                    ? 'Group updated successfully!'
                    : 'Group saved as draft',
              ),
              backgroundColor: Colors.green,
            ),
          );
        }
      } else {
        throw Exception(response.message ?? 'Failed to update group');
      }
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to save group: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _deleteClub() async {
    // Navigator.pop(context);
    final theme = Provider.of<ThemeProvider>(context, listen: false);

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: theme.backgroundColor,
        title: const Text('Delete Group'),
        content: const Text(
          'Are you sure you want to delete this group? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);

      try {
        final response = await ClubApiService.deleteClub(
          clubId: widget.existingClubId.toString(),
          site: _selectedCountry,
        );

        if (response == null || response['success'] != true) {
          throw Exception(response?['message'] ?? 'Failed to delete group');
        }

        if (!mounted) return;

        Navigator.pop(context, 'deleted');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Group deleted successfully'),
            backgroundColor: Colors.red,
          ),
        );
      } catch (e) {
        if (!mounted) return;
        _showError('Failed to delete group: $e');
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleController.dispose();
    _locationController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _websiteController.dispose();
    _facebookController.dispose();
    _instagramController.dispose();
    _merchandiseController.dispose();
    _descriptionController.dispose();
    _termsController.dispose();
    _locationFocusNode.dispose();
    _adminEmailController.dispose();
    userSearchController.dispose();
    for (var controller in _questionControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        // title: Image.asset('assets/logo-dark.png', height: 18),
        title: Column(
          children: [
            Text(
              widget.existingClubId != null ? 'EDIT GROUP' : 'CREATE GROUP',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade600,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _getTabTitle(),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          TextButton(
            onPressed: _isLoading ? null : _validateAndCreate,
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFFAE9159),
                    ),
                  )
                : Text(
                    widget.existingClubId != null ? 'Update' : 'Create',
                    style: TextStyle(
                      color: theme.primaryColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Header
          // Container(
          //   padding: const EdgeInsets.symmetric(vertical: 16),
          //   decoration: BoxDecoration(
          //     color: Colors.white,
          //     border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          //   ),
          //   child: Column(
          //     children: [
          //       Text(
          //         widget.existingClubId != null ? 'EDIT CLUB' : 'CREATE CLUB',
          //         style: TextStyle(
          //           fontSize: 12,
          //           fontWeight: FontWeight.w600,
          //           color: Colors.grey.shade600,
          //           letterSpacing: 1.2,
          //         ),
          //       ),
          //       const SizedBox(height: 4),
          //       Text(
          //         _getTabTitle(),
          //         style: const TextStyle(
          //           fontSize: 20,
          //           fontWeight: FontWeight.w600,
          //           color: Colors.black87,
          //         ),
          //       ),
          //     ],
          //   ),
          // ),

          // Tab Bar
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: theme.primaryColor,
              unselectedLabelColor: Colors.grey.shade600,
              indicatorColor: theme.primaryColor,
              indicatorWeight: 3,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
              tabs: const [
                Tab(text: 'Basic Details'),
                Tab(text: 'Group Profile'),
                Tab(text: 'Description'),
                Tab(text: 'Membership Questions'),
                Tab(text: 'Group Terms'),
                Tab(text: 'Administrators'),
                // Tab(text: 'Publish'),
              ],
            ),
          ),

          // Tab Views
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // Tab 1: Basic Details
                _BasicDetailsTab(
                  titleController: _titleController,
                  locationController: _locationController,
                  locationFocusNode: _locationFocusNode,
                  selectedCountry: _selectedCountry,
                  selectedCategoryIds: _selectedCategoryIds,
                  availableCategories: _availableCategories,
                  isLoadingCategories: _isLoadingCategories,
                  locationType: _locationType,
                  onLocationSelected: (name, lat, lng) {
                    _locationName = name;
                    _latitude = lat?.toString() ?? '';
                    _longitude = lng?.toString() ?? '';
                  },
                  onLocationTypeChanged: (type) {
                    print('Location type changed to: $type');
                    setState(() => _locationType = type);
                  },
                  onCategoryToggled: (categoryId) {
                    setState(() {
                      if (_selectedCategoryIds.contains(categoryId)) {
                        _selectedCategoryIds.remove(categoryId);
                      } else {
                        _selectedCategoryIds.add(categoryId);
                      }
                    });
                  },
                  onNext: () => _tabController.animateTo(1),
                  onStatusChanged: (value) =>
                      setState(() => _isPublished = value == 'publish'),
                  status: _isPublished ? 'publish' : 'draft',
                  isEditMode: widget.existingClubId != null,
                  onDelete: _deleteClub,
                ),

                // Tab 2: Club Profile
                _loadedTabs.contains(1)
                    ? _ClubProfileTab(
                        logoImage: _logoImage,
                        coverImage: _coverImage,
                        isLogoUploaded: _isLogoUploaded,
                        isCoverUploaded: _isCoverUploaded,
                        emailController: _emailController,
                        phoneController: _phoneController,
                        websiteController: _websiteController,
                        facebookController: _facebookController,
                        instagramController: _instagramController,
                        merchandiseController: _merchandiseController,
                        onPickLogo: () => _pickImage(true),
                        onPickCover: () => _pickImage(false),
                        onBack: () => _tabController.animateTo(0),
                        onNext: () => _tabController.animateTo(2),
                      )
                    : const Center(child: CircularProgressIndicator()),

                // Tab 3: Description
                _loadedTabs.contains(2)
                    ? _DescriptionTab(
                        controller: _descriptionController,
                        onBack: () => _tabController.animateTo(1),
                        onNext: () => _tabController.animateTo(3),
                      )
                    : const Center(child: CircularProgressIndicator()),

                // Tab 4: Membership Questions
                _loadedTabs.contains(3)
                    ? _MembershipQuestionsTab(
                        questionControllers: _questionControllers,
                        onAddQuestion: _addMembershipQuestion,
                        onRemoveQuestion: _removeMembershipQuestion,
                        onBack: () => _tabController.animateTo(2),
                        onNext: () => _tabController.animateTo(4),
                      )
                    : const Center(child: CircularProgressIndicator()),

                // Tab 5: Club Terms
                _loadedTabs.contains(4)
                    ? _ClubTermsTab(
                        controller: _termsController,
                        onBack: () => _tabController.animateTo(3),
                        onNext: () => _tabController.animateTo(5),
                      )
                    : const Center(child: CircularProgressIndicator()),

                // Tab 6: Administrators
                _loadedTabs.contains(5)
                    ? _AdministratorsTab(
                        // userSearchController: userSearchController,
                        administrators: _administrators,
                        onAddAdministrator: _addAdministrator,
                        onRemoveAdministrator: _removeAdministrator,
                        onBack: () => _tabController.animateTo(4),
                        onNext: () => _tabController.animateTo(6),
                      )
                    : const Center(child: CircularProgressIndicator()),

                // Tab 7: Publish
                // _loadedTabs.contains(6)
                //     ? _PublishTab(
                //         isPublished: _isPublished,
                //         onBack: () => _tabController.animateTo(5),
                //         onPublish: _validateAndCreate,
                //       )
                //     : const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _getTabTitle() {
    switch (_tabController.index) {
      case 0:
        return 'Basic Details';
      case 1:
        return 'Your group profile';
      case 2:
        return 'Describe your group';
      case 3:
        return 'Membership Questions';
      case 4:
        return 'Group Terms';
      case 5:
        return 'Group Administrators';
      case 6:
        return 'Save and Publish';
      default:
        return 'Basic Details';
    }
  }
}

class _CategoryShimmer extends StatelessWidget {
  const _CategoryShimmer();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: Colors.grey.shade300,
      highlightColor: Colors.grey.shade100,
      child: Column(
        children: List.generate(8, (index) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  height: 16,
                  width: 150 + (index * 10.0),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

// Basic Details Tab
class _BasicDetailsTab extends StatelessWidget {
  final TextEditingController titleController;
  final TextEditingController locationController;
  final FocusNode locationFocusNode;
  final String selectedCountry;
  final Set<int> selectedCategoryIds;
  final List<ClubCategory> availableCategories; // CHANGE TYPE
  final bool isLoadingCategories; // ADD THIS
  final int locationType;
  final Function(String name, double? lat, double? lng) onLocationSelected;
  final Function(int) onLocationTypeChanged;
  final Function(int) onCategoryToggled;
  final VoidCallback onNext;
  final String status; // 'publish' | 'draft'
  final ValueChanged<String> onStatusChanged;
  final bool isEditMode; // controls Delete button visibility
  final VoidCallback? onDelete;

  const _BasicDetailsTab({
    required this.titleController,
    required this.locationController,
    required this.locationFocusNode,
    required this.selectedCountry,
    required this.selectedCategoryIds,
    required this.availableCategories,
    required this.isLoadingCategories,
    required this.locationType,
    required this.onLocationSelected,
    required this.onLocationTypeChanged,
    required this.onCategoryToggled,
    required this.onNext,
    required this.status,
    required this.onStatusChanged,
    this.isEditMode = false,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Club Title
          const Row(
            children: [
              Text(
                'Group Title',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              SizedBox(width: 4),
              Text('*', style: TextStyle(color: Colors.red, fontSize: 14)),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: titleController,
            maxLength: 80,
            decoration: InputDecoration(
              hintText: 'Enter group title',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
              counterStyle: TextStyle(
                color: Colors.grey.shade500,
                fontSize: 12,
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Status toggle (Draft / Published)
          Row(
            children: [
              Expanded(
                child: _StatusToggleButton(
                  label: 'Draft',
                  isSelected: status == 'draft',
                  onTap: () => onStatusChanged('draft'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatusToggleButton(
                  label: 'Published',
                  isSelected: status == 'publish',
                  onTap: () => onStatusChanged('publish'),
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Categories
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Categories',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              if (!isLoadingCategories)
                TextButton(
                  onPressed: () {
                    // Toggle: if all are selected, clear; otherwise select all
                    final allSelected = availableCategories.every(
                      (c) => selectedCategoryIds.contains(c.termId),
                    );
                    if (allSelected) {
                      for (var category in availableCategories) {
                        if (selectedCategoryIds.contains(category.termId)) {
                          onCategoryToggled(category.termId);
                        }
                      }
                    } else {
                      for (var category in availableCategories) {
                        if (!selectedCategoryIds.contains(category.termId)) {
                          onCategoryToggled(category.termId);
                        }
                      }
                    }
                  },
                  child: Text(
                    availableCategories.every(
                          (c) => selectedCategoryIds.contains(c.termId),
                        )
                        ? 'Clear all'
                        : 'Select all',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          isLoadingCategories
              ? const _CategoryShimmer()
              : Column(
                  children: availableCategories.map((category) {
                    final isSelected = selectedCategoryIds.contains(
                      category.termId,
                    );
                    return InkWell(
                      onTap: () => onCategoryToggled(category.termId),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            // Custom checkbox so we control the size/colour exactly
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? theme.primaryColor
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: isSelected
                                      ? theme.primaryColor
                                      : Colors.grey.shade400,
                                  width: 1.5,
                                ),
                              ),
                              child: isSelected
                                  ? const Icon(
                                      Icons.check,
                                      size: 16,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                category.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: Colors.black87,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
          const SizedBox(height: 24),

          // Club Location Type
          const Row(
            children: [
              Text(
                'Group Type',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              SizedBox(width: 4),
              Text('*', style: TextStyle(color: Colors.red, fontSize: 14)),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                // ✅ Changed from String to int
                value: locationType,
                isExpanded: true,
                icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
                items: const [
                  DropdownMenuItem(value: 2, child: Text('Local')),
                  DropdownMenuItem(value: 1, child: Text('National')),
                  DropdownMenuItem(value: 3, child: Text('Worldwide')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    onLocationTypeChanged(value);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 16),

          // The place itself, for a local group only. A national or
          // worldwide group has no coordinates — that is what makes it one,
          // and it is why both bypass the distance filter when the app
          // lists them.
          if (locationType == 2)
            GooglePlaceAutoCompleteTextField(
              textEditingController: locationController,
              googleAPIKey: "AIzaSyDqDMSFVfl-tOgqaj4ZqA5I3HnobrIK6jg",
              focusNode: locationFocusNode,
              inputDecoration: InputDecoration(
                hintText: 'Group Location',
                hintStyle: TextStyle(color: Colors.grey.shade400),
                filled: true,
                fillColor: Colors.grey.shade50,
                prefixIcon: const Icon(Icons.location_on, color: Colors.grey),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: theme.primaryColor),
                ),
              ),
              debounceTime: 400,
              countries: [selectedCountry],
              isLatLngRequired: true,
              getPlaceDetailWithLatLng: (Prediction prediction) {
                onLocationSelected(
                  prediction.description ?? '',
                  double.tryParse(prediction.lat ?? ''),
                  double.tryParse(prediction.lng ?? ''),
                );
              },
              itemClick: (Prediction prediction) {
                locationController.text = prediction.description ?? '';
                locationFocusNode.unfocus();
              },
              isCrossBtnShown: true,
            ),
          const SizedBox(height: 32),

          // Delete (edit mode only)
          if (isEditMode)
            Center(
              child: TextButton(
                onPressed: onDelete,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                ),
                child: const Text(
                  'Delete this group',
                  style: TextStyle(
                    color: Colors.red,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),

          const SizedBox(height: 40),
        ],
      ),
    );
  }
}

class _StatusToggleButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _StatusToggleButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? theme.primaryColor : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? theme.primaryColor : Colors.grey.shade300,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.black87,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

// Club Profile Tab
class _ClubProfileTab extends StatelessWidget {
  final TextEditingController emailController;
  final TextEditingController phoneController;
  final TextEditingController websiteController;
  final TextEditingController facebookController;
  final TextEditingController instagramController;
  final TextEditingController merchandiseController;
  final VoidCallback onPickLogo;
  final VoidCallback onPickCover;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final ImageData? logoImage;
  final ImageData? coverImage;
  final bool isLogoUploaded;
  final bool isCoverUploaded;

  const _ClubProfileTab({
    required this.logoImage,
    required this.coverImage,
    required this.emailController,
    required this.phoneController,
    required this.websiteController,
    required this.facebookController,
    required this.instagramController,
    required this.merchandiseController,
    required this.onPickLogo,
    required this.onPickCover,
    required this.onBack,
    required this.onNext,
    required this.isLogoUploaded,
    required this.isCoverUploaded,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Club Logo
          const Text(
            'Group Logo',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Must be JPG or PNG image',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 12),
          _ImageUploadBox(
            image: logoImage,
            height: 120,
            onTap: onPickLogo,
            placeholderIcon: Icons.add_a_photo,
            isUploaded: isLogoUploaded,
          ),
          const SizedBox(height: 24),

          // Club Cover Image
          const Text(
            'Group Cover Image',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Add an image that best represents your group',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 12),
          _ImageUploadBox(
            image: coverImage,
            height: 150,
            onTap: onPickCover,
            placeholderIcon: Icons.add_a_photo,
            isUploaded: isCoverUploaded,
          ),
          const SizedBox(height: 24),

          // Email Address
          const Text(
            'Group Email Address',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'A system reminder email will be sent at this email identity',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              hintText: 'Enter email address',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Club Website
          const Text(
            'Group Website',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: websiteController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'https://example.com',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Facebook Page URL
          const Text(
            'Facebook Page',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: facebookController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'https://facebook.com/yourpage',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Instagram Username
          const Text(
            'Instagram Username',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: instagramController,
            decoration: InputDecoration(
              hintText: '@username',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Club Merchandise Link
          const Text(
            'Group Merchandise Link',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'If you sell group merchandise online, link it here',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: merchandiseController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'https://example.com/shop',
              hintStyle: TextStyle(color: Colors.grey.shade400),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.primaryColor),
              ),
            ),
          ),

          const SizedBox(height: 40),
        ],
      ),
    );
  }
}

// Description Tab with Quill Editor
class _DescriptionTab extends StatelessWidget {
  final QuillController controller;
  final VoidCallback onBack;
  final VoidCallback onNext;

  const _DescriptionTab({
    required this.controller,
    required this.onBack,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tell us more about your group',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Toolbar
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          border: Border(
                            bottom: BorderSide(color: Colors.grey.shade300),
                          ),
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(8),
                            topRight: Radius.circular(8),
                          ),
                        ),
                        child: QuillSimpleToolbar(
                          controller: controller,
                          config: const QuillSimpleToolbarConfig(
                            showAlignmentButtons: false,
                            showBackgroundColorButton: false,
                            showCenterAlignment: false,
                            showCodeBlock: false,
                            showColorButton: false,
                            showDirection: false,
                            showDividers: false,
                            showFontFamily: false,
                            showFontSize: false,
                            showHeaderStyle: false,
                            showIndent: false,
                            showInlineCode: false,
                            showJustifyAlignment: false,
                            showLeftAlignment: false,
                            showLink: false,
                            showListCheck: false,
                            showQuote: false,
                            showRightAlignment: false,
                            showSearchButton: false,
                            showSmallButton: false,
                            showStrikeThrough: false,
                            showClearFormat: false,
                            showSubscript: false,
                            showSuperscript: false,
                            showUndo: false,
                            showRedo: false,
                          ),
                        ),
                      ),
                      // Editor
                      Container(
                        height: 300,
                        padding: const EdgeInsets.all(12),
                        child: QuillEditor.basic(
                          controller: controller,
                          config: const QuillEditorConfig(
                            placeholder: 'Enter group description...',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// Membership Questions Tab
class _MembershipQuestionsTab extends StatelessWidget {
  final List<TextEditingController> questionControllers;
  final VoidCallback onAddQuestion;
  final Function(int) onRemoveQuestion;
  final VoidCallback onBack;
  final VoidCallback onNext;

  const _MembershipQuestionsTab({
    required this.questionControllers,
    required this.onAddQuestion,
    required this.onRemoveQuestion,
    required this.onBack,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'If you would like members to answer any questions before they join, please add them here.',
                  style: TextStyle(fontSize: 14, color: Colors.black87),
                ),
                const SizedBox(height: 24),

                // Question Fields
                ...List.generate(questionControllers.length, (index) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Colors.grey.shade300,
                        style: BorderStyle.solid,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'QUESTION *',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                            if (questionControllers.length > 1)
                              IconButton(
                                icon: const Icon(Icons.close, size: 20),
                                onPressed: () => onRemoveQuestion(index),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: questionControllers[index],
                          maxLines: 3,
                          decoration: InputDecoration(
                            hintText: 'Enter your question',
                            hintStyle: TextStyle(color: Colors.grey.shade400),
                            filled: true,
                            fillColor: Colors.grey.shade50,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: theme.primaryColor),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),

                // Add Another Button
                Center(
                  child: ElevatedButton.icon(
                    onPressed: onAddQuestion,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add another'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// Club Terms Tab
class _ClubTermsTab extends StatelessWidget {
  final QuillController controller;
  final VoidCallback onBack;
  final VoidCallback onNext;

  const _ClubTermsTab({
    required this.controller,
    required this.onBack,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'If you have any terms you\'d like new members to agree to, include them here.',
                  style: TextStyle(fontSize: 14, color: Colors.black87),
                ),
                const SizedBox(height: 16),

                // Quill Toolbar
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      // Toolbar
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          border: Border(
                            bottom: BorderSide(color: Colors.grey.shade300),
                          ),
                        ),
                        child: QuillSimpleToolbar(
                          controller: controller,
                          config: const QuillSimpleToolbarConfig(
                            showAlignmentButtons: false,
                            showBackgroundColorButton: false,
                            showCenterAlignment: false,
                            showCodeBlock: false,
                            showColorButton: false,
                            showDirection: false,
                            showDividers: false,
                            showFontFamily: false,
                            showFontSize: false,
                            showHeaderStyle: false,
                            showIndent: false,
                            showInlineCode: false,
                            showJustifyAlignment: false,
                            showLeftAlignment: false,
                            showLink: false,
                            showListCheck: false,
                            showQuote: false,
                            showRightAlignment: false,
                            showSearchButton: false,
                            showSmallButton: false,
                            showStrikeThrough: false,
                            showSubscript: false,
                            showSuperscript: false,
                          ),
                        ),
                      ),
                      // Editor
                      Container(
                        height: 300,
                        padding: const EdgeInsets.all(12),
                        child: QuillEditor.basic(
                          controller: controller,
                          config: const QuillEditorConfig(
                            placeholder: 'Enter group terms...',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AdministratorsTab extends StatefulWidget {
  final List<ClubAdministrator> administrators;
  final void Function(int userId, String username) onAddAdministrator;
  final Function(int) onRemoveAdministrator;
  final VoidCallback onBack;
  final VoidCallback onNext;

  const _AdministratorsTab({
    required this.administrators,
    required this.onAddAdministrator,
    required this.onRemoveAdministrator,
    required this.onBack,
    required this.onNext,
  });

  @override
  State<_AdministratorsTab> createState() => _AdministratorsTabState();
}

class _AdministratorsTabState extends State<_AdministratorsTab> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _debounce;

  List<dynamic> _searchResults = [];
  bool _isSearching = false;

  // Selected user (one at a time)
  int? _selectedUserId;
  String? _selectedUsername;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(query));
  }

  Future<void> _search(String query) async {
    if (query.trim().length < 3) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
      });
      return;
    }

    setState(() => _isSearching = true);

    try {
      final results = await PostsAPI.fetchTaggableEntities(
        search: query,
        entityType: 'users',
        taggedEntities: const [],
      );

      if (mounted) {
        setState(() {
          _searchResults = results;
          _isSearching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    }
  }

  void _selectUser(Map<String, dynamic> user) {
    final id = int.tryParse(user['entity_id'].toString());
    final username = (user['name'] ?? '').toString();

    if (id == null || username.isEmpty) return;

    // Block if already an admin
    final alreadyAdmin = widget.administrators.any(
      (a) =>
          a.userId ==
          id.toString(), // adjust field name if different on your model
    );
    if (alreadyAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That user is already an administrator')),
      );
      return;
    }

    setState(() {
      _selectedUserId = id;
      _selectedUsername = username;
      _searchResults = [];
    });
    _searchController.clear();
    _searchFocusNode.unfocus();
  }

  void _clearSelection() {
    setState(() {
      _selectedUserId = null;
      _selectedUsername = null;
    });
  }

  void _sendInvite() {
    if (_selectedUserId == null || _selectedUsername == null) return;
    widget.onAddAdministrator(_selectedUserId!, _selectedUsername!);
    _clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final hasSelection = _selectedUserId != null;

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Group administrators can create and manage events, accept new member requests and remove members. They cannot edit group details, unpublish or delete a group.',
                  style: TextStyle(fontSize: 14, color: Colors.black87),
                ),
                const SizedBox(height: 24),

                const Text(
                  'Invite by username',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),

                if (hasSelection)
                  _buildSelectedUserChip(theme)
                else
                  _buildSearchField(theme),

                // Inline results
                if (!hasSelection &&
                    _searchController.text.trim().length >= 3) ...[
                  const SizedBox(height: 6),
                  _buildResultsList(theme),
                ],

                const SizedBox(height: 12),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: hasSelection ? _sendInvite : null,
                    icon: const Icon(Icons.send, size: 18),
                    label: const Text('Send invite'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.grey.shade300,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 32),

                if (widget.administrators.isNotEmpty) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Current administrators',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      Text(
                        '${widget.administrators.length}',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade600,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ...List.generate(widget.administrators.length, (index) {
                    final admin = widget.administrators[index];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey.shade200),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: theme.primaryColor.withOpacity(
                              0.12,
                            ),
                            child: Icon(
                              admin.isActive
                                  ? Icons.person
                                  : Icons.mail_outline,
                              size: 18,
                              color: theme.primaryColor,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  admin.email,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.black87,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: admin.isActive
                                        ? Colors.green.withOpacity(0.12)
                                        : Colors.orange.withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    admin.status.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: admin.isActive
                                          ? Colors.green.shade700
                                          : Colors.orange.shade700,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: Colors.red.shade400,
                            ),
                            onPressed: () =>
                                widget.onRemoveAdministrator(index),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField(ThemeProvider theme) {
    return TextField(
      controller: _searchController,
      focusNode: _searchFocusNode,
      onChanged: (q) {
        _onSearchChanged(q);
        setState(() {}); // refresh suffix icon visibility
      },
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        hintText: 'Search by username...',
        hintStyle: TextStyle(color: Colors.grey.shade400),
        prefixIcon: Icon(Icons.search, color: Colors.grey.shade500),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchResults = []);
                },
              )
            : null,
        filled: true,
        fillColor: Colors.grey.shade50,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: theme.primaryColor),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
      ),
    );
  }

  Widget _buildResultsList(ThemeProvider theme) {
    if (_isSearching && _searchResults.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.grey.shade200),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (_searchResults.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.grey.shade200),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          'No users found',
          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade200),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _searchResults.length,
        separatorBuilder: (_, __) =>
            Divider(height: 1, color: Colors.grey.shade100),
        itemBuilder: (context, i) {
          final user = _searchResults[i] as Map<String, dynamic>;
          final username = (user['name'] ?? '').toString();
          final avatar = user['image'] as String?;

          return InkWell(
            onTap: () => _selectUser(user),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: theme.primaryColor.withOpacity(0.12),
                    backgroundImage: (avatar != null && avatar.isNotEmpty)
                        ? NetworkImage(avatar)
                        : null,
                    child: (avatar == null || avatar.isEmpty)
                        ? Text(
                            username.isNotEmpty
                                ? username[0].toUpperCase()
                                : '?',
                            style: TextStyle(
                              color: theme.primaryColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '@$username',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSelectedUserChip(ThemeProvider theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.primaryColor.withOpacity(0.08),
        border: Border.all(color: theme.primaryColor.withOpacity(0.3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: theme.primaryColor.withOpacity(0.18),
            child: Icon(Icons.person, size: 16, color: theme.primaryColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '@$_selectedUsername',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ),
          TextButton(
            onPressed: _clearSelection,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Change',
              style: TextStyle(
                color: Colors.grey.shade700,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImageUploadBox extends StatelessWidget {
  final ImageData? image;
  final double height;
  final VoidCallback onTap;
  final IconData placeholderIcon;
  final bool isUploaded;

  const _ImageUploadBox({
    required this.image,
    required this.height,
    required this.onTap,
    required this.placeholderIcon,
    this.isUploaded = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final hasImage = image != null;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: height,
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          border: Border.all(
            color: Colors.grey.shade300,
            width: 2,
            style: BorderStyle.solid,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: hasImage
            ? Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: image!.isRemote
                        ? Image.network(
                            image!.remoteUrl!,
                            // Decoded for no wider than the screen; the source can be far wider.
                            cacheWidth: decodeWidthFor(context),
                            width: double.infinity,
                            height: height,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: const Color(0xFFF0F0F0),
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.broken_image_outlined,
                                color: Colors.grey.shade400,
                                size: 20,
                              ),
                            ),
                          )
                        : Image.file(
                            image!.file!,
                            width: double.infinity,
                            height: height,
                            fit: BoxFit.cover,
                          ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isUploaded ? Colors.green : theme.primaryColor,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isUploaded
                                ? Icons.check_circle
                                : Icons.cloud_upload,
                            size: 16,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isUploaded ? 'Uploaded' : 'Upload',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(placeholderIcon, size: 40, color: Colors.grey.shade400),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: theme.primaryColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'Upload',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// Publish Club Modal
class _PublishClubModal extends StatelessWidget {
  final bool isPublished;
  final VoidCallback onPublish;
  final VoidCallback onSaveDraft;
  final VoidCallback? onDelete;

  const _PublishClubModal({
    required this.isPublished,
    required this.onPublish,
    required this.onSaveDraft,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    return Dialog(
      backgroundColor: theme.backgroundColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(
        width: MediaQuery.of(context).size.width * 0.9,
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Text(
              'EDIT GROUP',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade600,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Save and Publish',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 24),

            // Status Messages
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  _StatusRow(
                    icon: isPublished ? Icons.check_circle : Icons.cancel,
                    iconColor: isPublished ? theme.primaryColor : Colors.grey,
                    text: isPublished
                        ? 'Your group is currently published.'
                        : 'Your group is currently unpublished.',
                  ),
                  const SizedBox(height: 8),
                  _StatusRow(
                    icon: Icons.check_circle,
                    iconColor: theme.primaryColor,
                    text:
                        'You will be able to view and share it once it\'s live',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Action Buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.pop(context);
                      onSaveDraft();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.black87,
                      side: BorderSide(color: Colors.grey.shade300),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      'Save Draft',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(context);
                      onPublish();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(
                      isPublished ? 'Update Group' : 'Publish Group',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // Delete Button
            if (onDelete != null) ...[
              const SizedBox(height: 16),
              TextButton(
                onPressed: onDelete,
                child: const Text(
                  'DELETE GROUP',
                  style: TextStyle(
                    color: Colors.red,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// Status Row Widget
class _StatusRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String text;

  const _StatusRow({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, color: Colors.black87),
          ),
        ),
      ],
    );
  }
}
