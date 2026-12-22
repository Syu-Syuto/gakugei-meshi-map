-- Storage checks file information before delivering the image.
alter policy restaurant_photo_read on storage.objects using (
 bucket_id='restaurant-photos'
 and (storage.allow_only_operation('storage.object.get_authenticated')
   or storage.allow_only_operation('object.get_authenticated_info'))
 and public.can_read_restaurant_photo(name));
